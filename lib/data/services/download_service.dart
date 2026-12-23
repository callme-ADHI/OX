import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../../core/constants/ox_constants.dart';
import '../db/daos.dart';
import '../models/download_task.dart';
import '../models/resolved_link.dart';
import '../models/song.dart';
import 'link_resolver.dart';
import 'youtube_extractor.dart';

const _uuid = Uuid();

typedef FfmpegTranscodeFn = Future<FfmpegResult> Function(
  String inputPath,
  String outputPath,
);

typedef ProbeDurationFn = Future<Duration?> Function(String filePath);

class FfmpegResult {
  const FfmpegResult({required this.success, this.errorDetail});
  final bool success;
  final String? errorDetail;
}

/// On-device extraction and download queue supporting YouTube tracks/playlists,
/// direct audio URLs, and generic resolved streams.
class DownloadService {
  DownloadService({
    required this.downloadDao,
    required this.songDao,
    required this.playlistDao,
    required this.linkResolver,
    YouTubeExtractor? youtubeExtractor,
    Dio? dio,
    YoutubeExplode Function()? youtubeFactory,
    FfmpegTranscodeFn? ffmpegTranscode,
    ProbeDurationFn? probeDuration,
    Future<Directory> Function()? documentsDirProvider,
    Future<Directory> Function()? tempDirProvider,
  })  : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 20),
                receiveTimeout: const Duration(minutes: 5),
                followRedirects: true,
                maxRedirects: 5,
                headers: const {
                  'User-Agent':
                      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/126.0.0.0 Mobile Safari/537.36',
                  'Accept': '*/*',
                },
              ),
            ),
        _youtubeFactory = youtubeFactory ?? YoutubeExplode.new,
        _ffmpegTranscode = ffmpegTranscode ?? _defaultFfmpegTranscode,
        _probeDuration = probeDuration ?? _defaultProbeDuration,
        _documentsDirProvider =
            documentsDirProvider ?? getApplicationDocumentsDirectory,
        _tempDirProvider = tempDirProvider ?? getTemporaryDirectory {
    _youtubeExtractor = youtubeExtractor ??
        YouTubeExtractor(
          dio: _dio,
          youtubeFactory: _youtubeFactory,
          cacheDirProvider: _tempDirProvider,
        );
  }

  /// Cleans up leftover active download rows from prior killed sessions so they
  /// become one-tap retryable in History.
  Future<int> recoverInterruptedTasks() =>
      downloadDao.failOrphanedActiveTasks();

  /// Re-queues all failed tasks in creation order.
  Future<void> retryAllFailed() async {
    final failed = await downloadDao.getFailedTasks();
    for (final task in failed) {
      await retryTask(task.id);
    }
  }

  final DownloadDao downloadDao;
  final SongDao songDao;
  final PlaylistDao playlistDao;
  final LinkResolver linkResolver;
  late final YouTubeExtractor _youtubeExtractor;
  final Dio _dio;
  final YoutubeExplode Function() _youtubeFactory;
  final FfmpegTranscodeFn _ffmpegTranscode;
  final ProbeDurationFn _probeDuration;
  final Future<Directory> Function() _documentsDirProvider;
  final Future<Directory> Function() _tempDirProvider;

  final Queue<_QueuedJob> _pendingQueue = Queue<_QueuedJob>();
  final Set<String> _runningTaskIds = <String>{};
  final Set<String> _cancelledTaskIds = <String>{};
  final Map<String, CancelToken> _cancelTokens = <String, CancelToken>{};
  final Map<String, _PlaylistBatch> _batchesByTaskId = <String, _PlaylistBatch>{};

  static const Set<String> _directlyPlayableExts = {
    '.mp3',
    '.m4a',
    '.aac',
    '.wav',
    '.flac',
  };

  /// Enqueues one or more resolved tracks for download, optionally auto-creating
  /// an Ox playlist once all tasks in the batch finish.
  Future<List<String>> enqueueTracks(
    List<ResolvedTrackMeta> tracks, {
    String? autoCreatePlaylistName,
  }) async {
    if (tracks.isEmpty) return const [];

    final taskIds = <String>[];
    _PlaylistBatch? batch;
    if (autoCreatePlaylistName != null &&
        autoCreatePlaylistName.trim().isNotEmpty) {
      batch = _PlaylistBatch(
        playlistName: autoCreatePlaylistName.trim(),
        remainingCount: tracks.length,
      );
    }

    for (final meta in tracks) {
      final taskId = _uuid.v4();
      taskIds.add(taskId);
      final task = DownloadTask(
        id: taskId,
        sourceUrl: meta.sourceUrl,
        title: meta.title,
        artist: meta.artist,
        thumbnailUrl: meta.thumbnailUrl,
        duration: meta.duration,
        status: TaskStatus.queued,
        progress: 0.0,
        createdAt: DateTime.now(),
      );
      await downloadDao.upsertTask(task);
      if (batch != null) {
        batch.orderedTaskIds.add(taskId);
        _batchesByTaskId[taskId] = batch;
      }
      _pendingQueue.add(_QueuedJob(taskId: taskId, meta: meta));
    }

    _pumpQueue();
    return taskIds;
  }

  Future<void> cancelTask(String taskId) async {
    _cancelledTaskIds.add(taskId);
    _cancelTokens[taskId]?.cancel('Cancelled by user');
    _pendingQueue.removeWhere((job) => job.taskId == taskId);
    await downloadDao.markCancelled(taskId);
    await _finalizeBatchItem(taskId, createdSongId: null);
  }

  Future<void> retryTask(String taskId) async {
    final existing = await downloadDao.getTask(taskId);
    if (existing == null) return;

    _cancelledTaskIds.remove(taskId);
    await downloadDao.upsertTask(
      existing.copyWith(
        status: TaskStatus.queued,
        progress: 0.0,
        clearError: true,
      ),
    );

    final uri = LinkResolver.normalizeUri(existing.sourceUrl);
    final cls = uri != null ? LinkResolver.classifyUri(uri) : null;
    if (cls != null && cls.source == LinkSource.spotify && cls.isPlaylist) {
      // Preserve individual track metadata when retrying a Spotify playlist item
      // that lacked an individual track URI.
      _pendingQueue.add(
        _QueuedJob(
          taskId: taskId,
          meta: ResolvedTrackMeta(
            id: taskId,
            sourceUrl: existing.sourceUrl,
            title: existing.title,
            artist: existing.artist ?? 'Spotify Artist',
            source: LinkSource.spotify,
            duration: existing.duration,
            thumbnailUrl: existing.thumbnailUrl,
          ),
        ),
      );
      _pumpQueue();
      return;
    }

    final resolved = await linkResolver.resolve(existing.sourceUrl);
    if (!resolved.isSupported) {
      await downloadDao.markFailed(
        taskId,
        resolved.errorMessage ?? 'Source not supported',
      );
      return;
    }

    final matching = resolved.items.where(
      (item) => item.title.toLowerCase() == existing.title.toLowerCase(),
    );
    final meta = matching.isNotEmpty ? matching.first : resolved.items.first;
    _pendingQueue.add(_QueuedJob(taskId: taskId, meta: meta));
    _pumpQueue();
  }

  void _pumpQueue() {
    while (_runningTaskIds.length < OxConstants.maxConcurrentDownloads &&
        _pendingQueue.isNotEmpty) {
      final job = _pendingQueue.removeFirst();
      if (_cancelledTaskIds.contains(job.taskId)) {
        continue;
      }
      _runningTaskIds.add(job.taskId);
      unawaited(_runJob(job));
    }
  }

  Future<void> _runJob(_QueuedJob job) async {
    final taskId = job.taskId;
    final meta = job.meta;
    final cancelToken = CancelToken();
    _cancelTokens[taskId] = cancelToken;

    String? createdSongId;
    try {
      await downloadDao.updateProgress(
        taskId,
        0.0,
        status: TaskStatus.downloading,
      );

      final docsDir = await _documentsDirProvider();
      final tempDir = await _tempDirProvider();
      final audioDir = Directory(p.join(docsDir.path, 'ox_audio'));
      final artDir = Directory(p.join(docsDir.path, 'ox_artwork'));
      if (!await audioDir.exists()) await audioDir.create(recursive: true);
      if (!await artDir.exists()) await artDir.create(recursive: true);

      late final File finalAudioFile;
      if (meta.source == LinkSource.youtube || meta.source == LinkSource.spotify) {
        finalAudioFile = await _downloadYouTubeAudio(
          taskId: taskId,
          meta: meta,
          tempDir: tempDir,
          audioDir: audioDir,
          cancelToken: cancelToken,
        );
      } else if (meta.streamUrl != null || meta.source == LinkSource.direct) {
        finalAudioFile = await _downloadDirectAudio(
          taskId: taskId,
          meta: meta,
          tempDir: tempDir,
          audioDir: audioDir,
          cancelToken: cancelToken,
        );
      } else {
        throw const _UnsupportedSourceException(
          'Source not supported — no playable audio stream resolved.',
        );
      }

      if (_cancelledTaskIds.contains(taskId) || cancelToken.isCancelled) {
        if (await finalAudioFile.exists()) {
          await finalAudioFile.delete();
        }
        await downloadDao.markCancelled(taskId);
        return;
      }

      final songId = _uuid.v4();
      String? artworkPath;
      if (meta.thumbnailUrl != null && meta.thumbnailUrl!.isNotEmpty) {
        artworkPath = await _downloadThumbnail(
          meta.thumbnailUrl!,
          p.join(artDir.path, '$songId.jpg'),
        );
      }

      var resolvedDuration = meta.duration ?? Duration.zero;
      if (resolvedDuration <= Duration.zero) {
        final probed = await _probeDuration(finalAudioFile.path);
        if (probed != null && probed > Duration.zero) {
          resolvedDuration = probed;
        }
      }

      final song = Song(
        id: songId,
        filePath: finalAudioFile.path,
        title: meta.title,
        artist: meta.artist,
        duration: resolvedDuration,
        artworkPath: artworkPath,
        sourceUrl: meta.sourceUrl,
        addedAt: DateTime.now(),
      );
      await songDao.upsertSong(song);
      await downloadDao.markCompleted(taskId, song.id);
      createdSongId = song.id;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || _cancelledTaskIds.contains(taskId)) {
        await downloadDao.markCancelled(taskId);
      } else {
        final status = e.response?.statusCode;
        final msg = status != null
            ? 'HTTP $status during download'
            : (e.message ?? 'Network error during download');
        await downloadDao.markFailed(taskId, msg);
      }
    } on _CancelledException {
      await downloadDao.markCancelled(taskId);
    } on ExtractionFailedException catch (e) {
      await downloadDao.markFailed(taskId, e.message);
    } on _UnsupportedSourceException catch (e) {
      await downloadDao.markFailed(taskId, e.message);
    } catch (e) {
      await downloadDao.markFailed(taskId, e.toString());
    } finally {
      _cancelTokens.remove(taskId);
      _runningTaskIds.remove(taskId);
      await _finalizeBatchItem(taskId, createdSongId: createdSongId);
      _pumpQueue();
    }
  }

  Future<File> _downloadYouTubeAudio({
    required String taskId,
    required ResolvedTrackMeta meta,
    required Directory tempDir,
    required Directory audioDir,
    required CancelToken cancelToken,
  }) async {
    final safeName = _sanitizeFileName(meta.title);
    final shortId = taskId.substring(0, 6);
    final finalFile = File(p.join(audioDir.path, '${safeName}_$shortId.m4a'));

    final List<String> candidateVideoIds;
    if (meta.source == LinkSource.spotify &&
        (meta.videoId == null || meta.videoId!.trim().isEmpty)) {
      candidateVideoIds = await _youtubeExtractor.findSpotifyTrackMatches(
        title: meta.title,
        artist: meta.artist,
        duration: meta.duration,
      );
      if (candidateVideoIds.isEmpty) {
        throw const _UnsupportedSourceException(
          'Could not find an audio match for this Spotify track.',
        );
      }
    } else {
      final parsedUri = Uri.tryParse(meta.sourceUrl);
      final rawVideoId = meta.videoId ??
          (parsedUri != null
              ? LinkResolver.extractYouTubeVideoId(parsedUri)
              : null) ??
          VideoId.parseVideoId(meta.sourceUrl) ??
          meta.sourceUrl;
      candidateVideoIds = [rawVideoId];
    }

    ExtractionFailedException? lastExtractionFailure;
    for (final rawVideoId in candidateVideoIds.take(2)) {
      try {
        return await _extractAndDownloadVideoId(
          taskId: taskId,
          rawVideoId: rawVideoId,
          safeName: safeName,
          shortId: shortId,
          finalFile: finalFile,
          tempDir: tempDir,
          audioDir: audioDir,
          cancelToken: cancelToken,
        );
      } on ExtractionFailedException catch (e) {
        lastExtractionFailure = e;
      }
    }

    throw lastExtractionFailure ??
        ExtractionFailedException(YouTubeExtractor.defaultUnavailableMessage);
  }

  Future<File> _extractAndDownloadVideoId({
    required String taskId,
    required String rawVideoId,
    required String safeName,
    required String shortId,
    required File finalFile,
    required Directory tempDir,
    required Directory audioDir,
    required CancelToken cancelToken,
  }) async {
    var attemptIndex = 0;

    return _youtubeExtractor.extractAndConsume<File>(
      rawVideoId,
      shouldAbort: (err) =>
          err is _CancelledException ||
          _cancelledTaskIds.contains(taskId) ||
          cancelToken.isCancelled ||
          (err is DioException && CancelToken.isCancel(err)),
      (resolved) async {
        if (_cancelledTaskIds.contains(taskId) || cancelToken.isCancelled) {
          throw const _CancelledException();
        }
        if (attemptIndex > 0) {
          await downloadDao.updateProgress(
            taskId,
            0.0,
            status: TaskStatus.downloading,
          );
        }
        attemptIndex++;

        if (resolved.isHls) {
          return _transcodeRemoteHls(
            taskId: taskId,
            hlsUrl: resolved.url.toString(),
            audioDir: audioDir,
            safeName: safeName,
            shortId: shortId,
          );
        }

        final containerExt = resolved.containerName.isEmpty
            ? '.mp4'
            : '.${resolved.containerName}';
        final tempFile = File(p.join(tempDir.path, 'ox_yt_$taskId$containerExt'));

        var downloadedOk = false;
        final streamInfo = resolved.streamInfo;

        // 1. Prefer YoutubeExplode's chunked Range client FIRST when StreamInfo exists:
        // YouTube throttles/drops continuous single-GET transfers on googlevideo.com
        // (often stalling 60s+), whereas chunked Range streams finish at full speed (~1s).
        if (streamInfo != null) {
          final yt = _youtubeFactory();
          try {
            await _streamYouTubeToFile(
              yt: yt,
              taskId: taskId,
              streamInfo: streamInfo,
              tempFile: tempFile,
              cancelToken: cancelToken,
            );
            downloadedOk =
                await tempFile.exists() && await tempFile.length() > 0;
          } on _CancelledException {
            if (await tempFile.exists()) await tempFile.delete();
            rethrow;
          } catch (_) {
            if (await tempFile.exists()) await tempFile.delete();
          } finally {
            yt.close();
          }
        }

        // 2. Fallback / direct Innertube & yt-dlp path: download in 512KB HTTP Range
        // chunks when total length is known so YouTube CDN doesn't throttle single GETs.
        if (!downloadedOk) {
          try {
            if (resolved.totalBytes > 512 * 1024 &&
                (streamInfo == null || streamInfo.fragments.isEmpty)) {
              await _downloadInRangeChunks(
                url: resolved.url.toString(),
                destFile: tempFile,
                totalBytes: resolved.totalBytes,
                headers: resolved.headers,
                taskId: taskId,
                cancelToken: cancelToken,
              );
            } else {
              await _dio.download(
                resolved.url.toString(),
                tempFile.path,
                cancelToken: cancelToken,
                options: Options(
                  receiveTimeout: const Duration(seconds: 30),
                  headers: resolved.headers,
                ),
                onReceiveProgress: (received, total) {
                  final effectiveTotal =
                      total > 0 ? total : resolved.totalBytes;
                  if (effectiveTotal <= 0) return;
                  unawaited(
                    downloadDao.updateProgress(
                      taskId,
                      (received / effectiveTotal).clamp(0.0, 0.95),
                    ),
                  );
                },
              );
            }
            downloadedOk =
                await tempFile.exists() && await tempFile.length() > 0;
          } on DioException catch (dioErr) {
            if (CancelToken.isCancel(dioErr) ||
                _cancelledTaskIds.contains(taskId)) {
              if (await tempFile.exists()) await tempFile.delete();
              throw const _CancelledException();
            }
            if (await tempFile.exists()) await tempFile.delete();
            rethrow;
          } catch (_) {
            if (await tempFile.exists()) await tempFile.delete();
            rethrow;
          }
        }

        if (!downloadedOk) {
          if (await tempFile.exists()) await tempFile.delete();
          throw const _UnsupportedSourceException('Empty YouTube stream.');
        }

        if (_cancelledTaskIds.contains(taskId) || cancelToken.isCancelled) {
          if (await tempFile.exists()) await tempFile.delete();
          throw const _CancelledException();
        }

        final isNativeAac = resolved.containerName == 'mp4' &&
            resolved.isAudioOnly &&
            !resolved.audioCodec.contains('opus');

        if (isNativeAac) {
          await tempFile.copy(finalFile.path);
          if (await tempFile.exists()) await tempFile.delete();
          return finalFile;
        }

        await downloadDao.updateProgress(
          taskId,
          0.96,
          status: TaskStatus.converting,
        );
        final res = await _ffmpegTranscode(tempFile.path, finalFile.path);
        if (await tempFile.exists()) await tempFile.delete();
        if (!res.success || !await finalFile.exists()) {
          throw _UnsupportedSourceException(
            res.errorDetail ?? 'Audio conversion failed for downloaded stream.',
          );
        }
        return finalFile;
      },
    );
  }

  Future<void> _streamYouTubeToFile({
    required YoutubeExplode yt,
    required String taskId,
    required StreamInfo streamInfo,
    required File tempFile,
    required CancelToken cancelToken,
  }) async {
    final totalBytes = streamInfo.size.totalBytes;
    var receivedBytes = 0;
    var lastReportedAt = DateTime.fromMillisecondsSinceEpoch(0);

    final sink = tempFile.openWrite();
    try {
      final stream = yt.videos.streamsClient.get(streamInfo);
      await for (final chunk in stream) {
        if (_cancelledTaskIds.contains(taskId) || cancelToken.isCancelled) {
          throw const _CancelledException();
        }
        sink.add(chunk);
        receivedBytes += chunk.length;

        if (totalBytes > 0) {
          final now = DateTime.now();
          if (now.difference(lastReportedAt).inMilliseconds >= 150 ||
              receivedBytes >= totalBytes) {
            lastReportedAt = now;
            final progress = (receivedBytes / totalBytes).clamp(0.0, 0.95);
            await downloadDao.updateProgress(taskId, progress);
          }
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
  }

  /// Fetches a stream in 512 KB HTTP Range slices so CDNs (including
  /// `googlevideo.com`) cannot throttle or drop a single long-lived GET socket.
  Future<void> _downloadInRangeChunks({
    required String url,
    required File destFile,
    required int totalBytes,
    required Map<String, String> headers,
    required String taskId,
    required CancelToken cancelToken,
  }) async {
    const chunkSize = 512 * 1024;
    var offset = 0;
    var lastReportedAt = DateTime.fromMillisecondsSinceEpoch(0);
    final sink = destFile.openWrite();

    try {
      while (offset < totalBytes) {
        if (_cancelledTaskIds.contains(taskId) || cancelToken.isCancelled) {
          throw const _CancelledException();
        }

        final end =
            (offset + chunkSize - 1).clamp(offset, totalBytes - 1).toInt();
        late final Response<List<int>> response;
        for (var attempt = 0;; attempt++) {
          try {
            response = await _dio.get<List<int>>(
              url,
              cancelToken: cancelToken,
              options: Options(
                responseType: ResponseType.bytes,
                receiveTimeout: const Duration(seconds: 20),
                headers: {
                  ...headers,
                  'Range': 'bytes=$offset-$end',
                },
                validateStatus: (s) => s == 200 || s == 206,
              ),
            );
            break;
          } on DioException catch (e) {
            final status = e.response?.statusCode;
            final isPermanentHttp = status == 403 || status == 404 || status == 410;
            if (CancelToken.isCancel(e) ||
                _cancelledTaskIds.contains(taskId) ||
                isPermanentHttp ||
                attempt >= 2) {
              rethrow;
            }
            await Future<void>.delayed(const Duration(milliseconds: 300));
          }
        }

        final chunk = response.data ?? const <int>[];
        if (chunk.isEmpty) break;
        sink.add(chunk);
        offset += chunk.length;

        final now = DateTime.now();
        if (now.difference(lastReportedAt).inMilliseconds >= 150 ||
            offset >= totalBytes) {
          lastReportedAt = now;
          await downloadDao.updateProgress(
            taskId,
            (offset / totalBytes).clamp(0.0, 0.95),
          );
        }

        // If server ignored Range and returned the full body in HTTP 200, stop cleanly.
        if (response.statusCode == 200) {
          break;
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
  }

  Future<File> _downloadDirectAudio({
    required String taskId,
    required ResolvedTrackMeta meta,
    required Directory tempDir,
    required Directory audioDir,
    required CancelToken cancelToken,
  }) async {
    final downloadUrl = meta.streamUrl ?? meta.sourceUrl;
    final parsedUri = Uri.parse(downloadUrl);
    var ext = p.extension(parsedUri.path).toLowerCase();
    final safeName = _sanitizeFileName(meta.title);
    final shortId = taskId.substring(0, 6);

    // HLS manifests (.m3u8) reference relative remote segments and must run via FFmpeg URL input.
    if (ext == '.m3u8' || parsedUri.path.toLowerCase().contains('.m3u8')) {
      return _transcodeRemoteHls(
        taskId: taskId,
        hlsUrl: downloadUrl,
        audioDir: audioDir,
        safeName: safeName,
        shortId: shortId,
      );
    }

    final hasKnownExt = ext.isNotEmpty && ext.length <= 6;
    final tempFile = File(
      p.join(tempDir.path, 'ox_dl_$taskId${hasKnownExt ? ext : '.tmp'}'),
    );
    var lastReportedAt = DateTime.fromMillisecondsSinceEpoch(0);

    final response = await _dio.download(
      downloadUrl,
      tempFile.path,
      cancelToken: cancelToken,
      options: Options(
        headers: {
          if (meta.source == LinkSource.generic) 'Referer': meta.sourceUrl,
        },
      ),
      onReceiveProgress: (received, total) {
        if (total <= 0) return;
        final now = DateTime.now();
        if (now.difference(lastReportedAt).inMilliseconds >= 150 ||
            received >= total) {
          lastReportedAt = now;
          unawaited(
            downloadDao.updateProgress(
              taskId,
              (received / total).clamp(0.0, 0.96),
            ),
          );
        }
      },
    );

    final ct =
        response.headers.value(Headers.contentTypeHeader)?.toLowerCase() ?? '';
    if (ct.contains('text/html')) {
      if (await tempFile.exists()) await tempFile.delete();
      throw const _UnsupportedSourceException(
        'Downloaded response was an HTML webpage instead of audio.',
      );
    }
    if (ct.contains('mpegurl')) {
      if (await tempFile.exists()) await tempFile.delete();
      return _transcodeRemoteHls(
        taskId: taskId,
        hlsUrl: downloadUrl,
        audioDir: audioDir,
        safeName: safeName,
        shortId: shortId,
      );
    }

    if (!hasKnownExt) {
      ext = await _detectFileExt(tempFile, ct);
    }

    if (_directlyPlayableExts.contains(ext)) {
      final finalFile = File(p.join(audioDir.path, '${safeName}_$shortId$ext'));
      await tempFile.copy(finalFile.path);
      if (await tempFile.exists()) await tempFile.delete();
      return finalFile;
    }

    // Remux/transcode video or exotic audio containers (e.g. .mp4/.webm/.ogg/.opus) to .m4a.
    await downloadDao.updateProgress(
      taskId,
      0.96,
      status: TaskStatus.converting,
    );
    final finalFile = File(p.join(audioDir.path, '${safeName}_$shortId.m4a'));
    final res = await _ffmpegTranscode(tempFile.path, finalFile.path);
    if (await tempFile.exists()) await tempFile.delete();
    if (!res.success || !await finalFile.exists()) {
      throw _UnsupportedSourceException(
        res.errorDetail ?? 'Audio conversion failed for downloaded file.',
      );
    }
    return finalFile;
  }

  Future<File> _transcodeRemoteHls({
    required String taskId,
    required String hlsUrl,
    required Directory audioDir,
    required String safeName,
    required String shortId,
  }) async {
    await downloadDao.updateProgress(
      taskId,
      0.5,
      status: TaskStatus.converting,
    );
    final finalFile = File(p.join(audioDir.path, '${safeName}_$shortId.m4a'));
    final res = await _ffmpegTranscode(hlsUrl, finalFile.path);
    if (!res.success || !await finalFile.exists()) {
      throw _UnsupportedSourceException(
        res.errorDetail ?? 'HLS stream conversion failed.',
      );
    }
    return finalFile;
  }

  Future<String> _detectFileExt(File file, String contentType) async {
    final ctExt = _extFromContentType(contentType);
    if (ctExt != null) return ctExt;

    try {
      final raf = await file.open();
      try {
        final header = await raf.read(12);
        if (header.length >= 4) {
          if (header[0] == 0x49 && header[1] == 0x44 && header[2] == 0x33) {
            return '.mp3'; // ID3
          }
          if (header[0] == 0xFF && (header[1] & 0xE0) == 0xE0) {
            return '.mp3'; // MPEG frame sync
          }
          if (header[0] == 0x66 &&
              header[1] == 0x4C &&
              header[2] == 0x61 &&
              header[3] == 0x43) {
            return '.flac'; // fLaC
          }
          if (header[0] == 0x4F &&
              header[1] == 0x67 &&
              header[2] == 0x67 &&
              header[3] == 0x53) {
            return '.ogg'; // OggS
          }
          if (header[0] == 0x1A &&
              header[1] == 0x45 &&
              header[2] == 0xDF &&
              header[3] == 0xA3) {
            return '.webm'; // EBML/WebM/MKV
          }
          if (header.length >= 12 &&
              header[0] == 0x52 &&
              header[1] == 0x49 &&
              header[2] == 0x46 &&
              header[3] == 0x46 &&
              header[8] == 0x57 &&
              header[9] == 0x41 &&
              header[10] == 0x56 &&
              header[11] == 0x45) {
            return '.wav'; // RIFF....WAVE
          }
          if (header.length >= 12 &&
              header[4] == 0x66 &&
              header[5] == 0x74 &&
              header[6] == 0x79 &&
              header[7] == 0x70) {
            final brand = String.fromCharCodes(header.sublist(8, 12));
            return brand == 'M4A ' ? '.m4a' : '.mp4';
          }
        }
      } finally {
        await raf.close();
      }
    } catch (_) {
      // Fallback below.
    }
    return '.mp3';
  }

  String? _extFromContentType(String contentType) {
    if (contentType.contains('audio/mp4') ||
        contentType.contains('audio/m4a') ||
        contentType.contains('audio/x-m4a')) {
      return '.m4a';
    }
    if (contentType.contains('audio/mpeg') || contentType.contains('audio/mp3')) {
      return '.mp3';
    }
    if (contentType.contains('audio/aac')) return '.aac';
    if (contentType.contains('audio/wav') ||
        contentType.contains('audio/x-wav')) {
      return '.wav';
    }
    if (contentType.contains('audio/flac')) return '.flac';
    if (contentType.contains('audio/ogg')) return '.ogg';
    if (contentType.contains('audio/webm')) return '.webm';
    if (contentType.contains('video/webm')) return '.webm';
    if (contentType.contains('video/quicktime')) return '.mov';
    if (contentType.contains('video/x-matroska')) return '.mkv';
    if (contentType.contains('video/mp4')) return '.mp4';
    return null;
  }

  Future<String?> _downloadThumbnail(String url, String destPath) async {
    try {
      await _dio.download(url, destPath);
      final file = File(destPath);
      if (await file.exists() && await file.length() > 0) {
        return destPath;
      }
    } catch (_) {
      // Non-fatal: song can still be saved without cover image.
    }
    return null;
  }

  Future<void> _finalizeBatchItem(
    String taskId, {
    required String? createdSongId,
  }) async {
    final batch = _batchesByTaskId[taskId];
    if (batch == null) return;

    final alreadyAccounted = batch.settledTaskIds.add(taskId);
    if (createdSongId != null) {
      _batchesByTaskId.remove(taskId);
      batch.songIdByTaskId[taskId] = createdSongId;
      if (batch.createdPlaylistId != null) {
        await playlistDao.addSongToPlaylist(
          batch.createdPlaylistId!,
          createdSongId,
        );
      }
    }

    if (alreadyAccounted) {
      batch.remainingCount -= 1;
    }

    if (batch.remainingCount <= 0 &&
        batch.createdPlaylistId == null &&
        batch.songIdByTaskId.isNotEmpty) {
      final orderedSongIds = <String>[
        for (final tid in batch.orderedTaskIds) ?batch.songIdByTaskId[tid],
      ];
      if (orderedSongIds.isNotEmpty) {
        final created = await playlistDao.createPlaylist(
          batch.playlistName,
          initialSongIds: orderedSongIds,
        );
        batch.createdPlaylistId = created.id;
      }
    }
  }

  static Future<FfmpegResult> _defaultFfmpegTranscode(
    String inputPath,
    String outputPath,
  ) async {
    if (!Platform.isAndroid && !Platform.isIOS && !Platform.isMacOS) {
      return const FfmpegResult(
        success: false,
        errorDetail: 'FFmpeg plugin unavailable on this platform.',
      );
    }
    try {
      final session = await FFmpegKit.executeWithArguments([
        '-y',
        '-i',
        inputPath,
        '-vn',
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        '-movflags',
        '+faststart',
        outputPath,
      ]);
      final code = await session.getReturnCode();
      if (ReturnCode.isSuccess(code)) {
        return const FfmpegResult(success: true);
      }
      final logs = (await session.getOutput())?.trim();
      final tail = logs == null || logs.isEmpty
          ? 'FFmpeg exited with code ${code?.getValue()}'
          : logs.split('\n').last.trim();
      return FfmpegResult(success: false, errorDetail: tail);
    } on MissingPluginException {
      return const FfmpegResult(
        success: false,
        errorDetail: 'FFmpeg plugin unavailable on this platform.',
      );
    } on PlatformException catch (e) {
      return FfmpegResult(
        success: false,
        errorDetail: e.message ?? 'FFmpeg execution error.',
      );
    }
  }

  static Future<Duration?> _defaultProbeDuration(String filePath) async {
    if (!Platform.isAndroid && !Platform.isIOS && !Platform.isMacOS) {
      return null;
    }
    try {
      final session = await FFprobeKit.getMediaInformation(filePath);
      final info = session.getMediaInformation();
      final durationStr = info?.getDuration();
      if (durationStr == null) return null;
      final seconds = double.tryParse(durationStr);
      if (seconds == null ||
          seconds <= 0 ||
          seconds.isNaN ||
          seconds.isInfinite) {
        return null;
      }
      return Duration(milliseconds: (seconds * 1000).round());
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }

  String _sanitizeFileName(String input) {
    final cleaned = input
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .replaceAll(RegExp(r'\s+'), '_')
        .trim();
    if (cleaned.isEmpty) return 'track';
    return cleaned.length > 48 ? cleaned.substring(0, 48) : cleaned;
  }
}

class _QueuedJob {
  _QueuedJob({required this.taskId, required this.meta});
  final String taskId;
  final ResolvedTrackMeta meta;
}

class _PlaylistBatch {
  _PlaylistBatch({
    required this.playlistName,
    required this.remainingCount,
  });

  final String playlistName;
  int remainingCount;
  String? createdPlaylistId;
  final List<String> orderedTaskIds = [];
  final Set<String> settledTaskIds = {};
  final Map<String, String> songIdByTaskId = {};
}

class _CancelledException implements Exception {
  const _CancelledException();
}

class _UnsupportedSourceException implements Exception {
  const _UnsupportedSourceException(this.message);
  final String message;
}
