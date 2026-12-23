import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../../core/constants/ox_constants.dart';

/// Playable stream resolution emitted by an [ExtractionStrategy].
class ResolvedStream {
  const ResolvedStream({
    required this.videoId,
    required this.url,
    required this.strategyName,
    required this.containerName,
    this.audioCodec = '',
    this.isAudioOnly = true,
    this.isHls = false,
    this.totalBytes = 0,
    this.headers = const <String, String>{},
    this.streamInfo,
  });

  final String videoId;
  final Uri url;
  final String strategyName;
  final String containerName;
  final String audioCodec;
  final bool isAudioOnly;
  final bool isHls;
  final int totalBytes;
  final Map<String, String> headers;
  final StreamInfo? streamInfo;
}

class ExtractionFailedException implements Exception {
  const ExtractionFailedException(
    this.message, {
    this.attempts = const <String>[],
  });

  final String message;
  final List<String> attempts;

  @override
  String toString() => message;
}

/// Shared up-to-date Innertube client contexts used by extraction strategies
/// and link metadata resolution.
class OxYoutubeClients {
  OxYoutubeClients._();

  /// iOS Producer client (`IOS_PRODUCER`) — currently serves non-PO-token
  /// H.264/MP4A (`itag 139/140`) direct streams and HLS playlists cleanly.
  static final YoutubeApiClient iosProducer = YoutubeApiClient(
    {
      'context': {
        'client': {
          'clientName': 'IOS_PRODUCER',
          'clientVersion': '0.147.945',
          'deviceMake': 'Apple',
          'deviceModel': 'iPhone16,2',
          'userAgent':
              'com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
          'osName': 'iPhone',
          'osVersion': '18.3.2.22D82',
          'hl': 'en',
          'gl': 'US',
          'timeZone': 'UTC',
          'utcOffsetMinutes': 0,
        },
      },
    },
    'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
    headers: const {
      'X-YouTube-Client-Name': '92',
      'X-YouTube-Client-Version': '0.147.945',
    },
  );

  /// visionOS client (`VISIONOS`) — bypasses JS player deciphering and often
  /// serves direct non-PO-token streams when paired with a session visitor ID.
  static final YoutubeApiClient visionOs = YoutubeApiClient(
    {
      'context': {
        'client': {
          'clientName': 'VISIONOS',
          'clientVersion': '1.02',
          'deviceMake': 'Apple',
          'deviceModel': 'RealityDevice17,1',
          'userAgent':
              'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15',
          'osName': 'visionOS',
          'osVersion': '26.5.23O471',
          'hl': 'en',
          'gl': 'US',
          'timeZone': 'UTC',
          'utcOffsetMinutes': 0,
        },
      },
    },
    'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
    headers: const {
      'X-YouTube-Client-Name': '101',
      'X-YouTube-Client-Version': '1.02',
    },
  );

  /// Updated Android client (`21.26.364`) matching recent yt-dlp presets.
  static final YoutubeApiClient androidLatest = YoutubeApiClient(
    {
      'context': {
        'client': {
          'clientName': 'ANDROID',
          'clientVersion': '21.26.364',
          'androidSdkVersion': 30,
          'userAgent':
              'com.google.android.youtube/21.26.364 (Linux; U; Android 11) gzip',
          'osName': 'Android',
          'osVersion': '11',
          'hl': 'en',
          'timeZone': 'UTC',
          'utcOffsetMinutes': 0,
        },
      },
    },
    'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
    headers: const {
      'X-YouTube-Client-Name': '3',
      'X-YouTube-Client-Version': '21.26.364',
    },
  );

  /// Updated Android VR client (`1.65.10`) with Oculus Quest 3 UA & headers.
  static final YoutubeApiClient androidVrLatest = YoutubeApiClient(
    {
      'context': {
        'client': {
          'clientName': 'ANDROID_VR',
          'clientVersion': '1.65.10',
          'deviceMake': 'Oculus',
          'deviceModel': 'Quest 3',
          'androidSdkVersion': 32,
          'userAgent':
              'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip',
          'osName': 'Android',
          'osVersion': '12L',
          'hl': 'en',
          'timeZone': 'UTC',
          'utcOffsetMinutes': 0,
        },
      },
    },
    'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
    headers: const {
      'X-YouTube-Client-Name': '28',
      'X-YouTube-Client-Version': '1.65.10',
    },
  );

  /// Updated iOS client (`21.26.4`) matching recent yt-dlp presets.
  static final YoutubeApiClient iosLatest = YoutubeApiClient(
    {
      'context': {
        'client': {
          'clientName': 'IOS',
          'clientVersion': '21.26.4',
          'deviceMake': 'Apple',
          'deviceModel': 'iPhone16,2',
          'userAgent':
              'com.google.ios.youtube/21.26.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
          'osName': 'iPhone',
          'osVersion': '18.3.2.22D82',
          'hl': 'en',
          'gl': 'US',
          'timeZone': 'UTC',
          'utcOffsetMinutes': 0,
        },
      },
    },
    'https://www.youtube.com/youtubei/v1/player?key=AIzaSyB-63vPrdThhKuerbB2N_l7Kwwcxj6yUAc&prettyPrint=false',
    headers: const {
      'X-YouTube-Client-Name': '5',
      'X-YouTube-Client-Version': '21.26.4',
    },
  );

  /// Clones [client] with watch-page `visitorData` + `X-Goog-Visitor-Id` attached.
  static YoutubeApiClient withVisitorData(
    YoutubeApiClient client,
    String visitorData,
  ) {
    final payloadCopy = jsonDecode(jsonEncode(client.payload)) as Map<String, dynamic>;
    final ctx = (payloadCopy['context'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
    final cli = (ctx['client'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
    cli['visitorData'] = visitorData;
    ctx['client'] = cli;
    payloadCopy['context'] = ctx;
    return YoutubeApiClient(
      payloadCopy,
      client.apiUrl,
      headers: {
        ...client.headers,
        'X-Goog-Visitor-Id': visitorData,
      },
    );
  }
}

abstract class ExtractionStrategy {
  String get name;

  Future<ResolvedStream?> tryExtract(String videoId);
}

/// Shared Innertube / YoutubeExplode manifest extraction helpers used by
/// client-context strategies.
class _ClientContextExtractor {
  _ClientContextExtractor({
    required this.strategyName,
    required this.clients,
    required this.youtubeFactory,
    required this.dio,
    this.allowWatchPageFallback = false,
    this.attachVisitorData = false,
  });

  final String strategyName;
  final List<YoutubeApiClient> clients;
  final YoutubeExplode Function() youtubeFactory;
  final Dio dio;
  final bool allowWatchPageFallback;
  final bool attachVisitorData;

  Future<ResolvedStream?> extractFromClients(String videoId) async {
    YoutubeExplode? yt;
    try {
      yt = youtubeFactory();
    } catch (_) {
      yt = null;
    }

    try {
      // Optionally enrich clients with session visitorData on watch-page-enabled strategies.
      List<YoutubeApiClient> effectiveClients = clients;
      if (attachVisitorData) {
        final vd = await _fetchVisitorData(videoId);
        if (vd != null && vd.isNotEmpty) {
          effectiveClients = [
            for (final c in clients) OxYoutubeClients.withVisitorData(c, vd),
            ...clients,
          ];
        }
      }

      for (final client in effectiveClients) {
        final clientHeaders = _headersForClient(client);

        // 1. Fast Direct Innertube /youtubei/v1/player JSON parse + past-1MB Range verify:
        // Runs before YoutubeExplode.getManifest so broken video-stream 403 checks
        // (e.g. itag 137) and WatchPage retries never starve downloadable audio streams.
        final direct = await _tryDirectInnertubePlayer(
          videoId: videoId,
          client: client,
          headers: clientHeaders,
        );
        if (direct.stream != null) return direct.stream;

        // If this client already served direct HTTPS audio URLs that were blocked
        // (e.g. 403 past 1 MiB GVS PO-token wall), getManifest for the same client
        // will only re-fetch those blocked URLs — skip straight to the next client.
        if (direct.sawBlockedDirectUrls && !allowWatchPageFallback) {
          continue;
        }

        // 2. Fallback to youtube_explode_dart manifest (handles signatureCipher / DASH / HLS)
        // with a tight per-call timeout so 5x internal retries never stall the strategy.
        if (yt != null) {
          final wpModes =
              allowWatchPageFallback ? const [false, true] : const [false];
          for (final requireWatchPage in wpModes) {
            try {
              final manifest = await yt.videos.streamsClient
                  .getManifest(
                    videoId,
                    ytClients: [client],
                    requireWatchPage: requireWatchPage,
                  )
                  .timeout(const Duration(seconds: 6));
              final chosen = _pickBestStream(manifest);
              if (chosen != null) {
                if (chosen is! HlsAudioStreamInfo &&
                    chosen is! HlsMuxedStreamInfo &&
                    chosen.container != StreamContainer.m3u8) {
                  final probe = await _probeStreamRange(
                    chosen.url.toString(),
                    clientHeaders,
                    knownContentLength: chosen.size.totalBytes,
                  );
                  if (!probe.ok) continue;
                }
                return ResolvedStream(
                  videoId: videoId,
                  url: chosen.url,
                  strategyName: strategyName,
                  containerName: chosen.container.name.toLowerCase(),
                  audioCodec: chosen is AudioOnlyStreamInfo
                      ? chosen.audioCodec.toLowerCase()
                      : '',
                  isAudioOnly: chosen is AudioOnlyStreamInfo,
                  isHls: chosen.container == StreamContainer.m3u8 ||
                      chosen is HlsAudioStreamInfo ||
                      chosen is HlsMuxedStreamInfo,
                  totalBytes: chosen.size.totalBytes,
                  headers: clientHeaders,
                  streamInfo: chosen,
                );
              }
            } catch (_) {
              // Try next mode or next client context.
            }
          }
        }
      }
      return null;
    } finally {
      yt?.close();
    }
  }

  Future<String?> _fetchVisitorData(String videoId) async {
    try {
      final resp = await dio.get<String>(
        'https://www.youtube.com/watch?v=$videoId',
        options: Options(
          responseType: ResponseType.plain,
          sendTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 5),
          headers: const {
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
          },
          validateStatus: (s) => s == 200,
        ),
      );
      final body = resp.data;
      if (body == null || body.isEmpty) return null;
      final m = RegExp(r'"visitorData"\s*:\s*"([^"]+)"').firstMatch(body);
      return m?.group(1);
    } catch (_) {
      return null;
    }
  }

  Future<({ResolvedStream? stream, bool sawBlockedDirectUrls})>
      _tryDirectInnertubePlayer({
    required String videoId,
    required YoutubeApiClient client,
    required Map<String, String> headers,
  }) async {
    var sawBlockedDirectUrls = false;
    try {
      final payload = Map<String, dynamic>.from(client.payload)
        ..['videoId'] = videoId
        ..putIfAbsent('contentCheckOk', () => true)
        ..putIfAbsent('racyCheckOk', () => true);

      final response = await dio.post<dynamic>(
        client.apiUrl,
        data: payload,
        options: Options(
          sendTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 6),
          headers: {
            'Content-Type': 'application/json',
            ...headers,
          },
          validateStatus: (s) => s != null && s < 400,
        ),
      );

      final Map<String, dynamic> map = response.data is Map<String, dynamic>
          ? response.data as Map<String, dynamic>
          : json.decode(response.data.toString()) as Map<String, dynamic>;

      final streamingData = map['streamingData'];
      if (streamingData is! Map<String, dynamic>) {
        return (stream: null, sawBlockedDirectUrls: false);
      }

      final adaptive = streamingData['adaptiveFormats'];
      if (adaptive is List) {
        final audioCandidates = <Map<String, dynamic>>[];
        for (final entry in adaptive) {
          if (entry is! Map) continue;
          final rawUrl = entry['url']?.toString();
          if (rawUrl == null || rawUrl.isEmpty) continue;
          final mime = (entry['mimeType']?.toString() ?? '').toLowerCase();
          if (mime.startsWith('audio/')) {
            audioCandidates.add(Map<String, dynamic>.from(entry));
          }
        }

        // Prefer native MP4/AAC audio first, then highest bitrate.
        audioCandidates.sort((a, b) {
          final mimeA = (a['mimeType']?.toString() ?? '').toLowerCase();
          final mimeB = (b['mimeType']?.toString() ?? '').toLowerCase();
          final aIsM4a = mimeA.contains('audio/mp4') && !mimeA.contains('opus');
          final bIsM4a = mimeB.contains('audio/mp4') && !mimeB.contains('opus');
          if (aIsM4a != bIsM4a) return bIsM4a ? 1 : -1;
          final bitA = (a['bitrate'] as num?)?.toInt() ?? 0;
          final bitB = (b['bitrate'] as num?)?.toInt() ?? 0;
          return bitB.compareTo(bitA);
        });

        for (final candidate in audioCandidates) {
          final rawUrl = candidate['url'].toString();
          var contentLen =
              int.tryParse(candidate['contentLength']?.toString() ?? '') ?? 0;

          final probe = await _probeStreamRange(
            rawUrl,
            headers,
            knownContentLength: contentLen,
          );
          if (!probe.ok) {
            sawBlockedDirectUrls = true;
            // YouTube enforces the 1 MiB GVS PO-token wall per client session;
            // skip remaining large formats from this same blocked client response.
            if (probe.blockedPast1Mb && contentLen > 1048576) break;
            continue;
          }
          if (contentLen <= 0 && probe.totalBytes > 0) {
            contentLen = probe.totalBytes;
          }

          final mime = (candidate['mimeType']?.toString() ?? '').toLowerCase();
          final container = mime.contains('webm') ? 'webm' : 'mp4';
          final codec = mime.contains('opus') ? 'opus' : 'mp4a';

          return (
            stream: ResolvedStream(
              videoId: videoId,
              url: Uri.parse(rawUrl),
              strategyName: '$strategyName (innertube)',
              containerName: container,
              audioCodec: codec,
              isAudioOnly: true,
              totalBytes: contentLen,
              headers: headers,
            ),
            sawBlockedDirectUrls: false,
          );
        }
      }

      if (!sawBlockedDirectUrls) {
        final hlsUrl = streamingData['hlsManifestUrl']?.toString();
        if (hlsUrl != null && hlsUrl.isNotEmpty) {
          return (
            stream: ResolvedStream(
              videoId: videoId,
              url: Uri.parse(hlsUrl),
              strategyName: '$strategyName (hls)',
              containerName: 'm3u8',
              isAudioOnly: false,
              isHls: true,
              headers: headers,
            ),
            sawBlockedDirectUrls: false,
          );
        }
      }
    } catch (_) {
      // Allow outer extractor to continue through remaining strategies.
    }
    return (stream: null, sawBlockedDirectUrls: sawBlockedDirectUrls);
  }

  Future<({bool ok, int totalBytes, bool blockedPast1Mb})> _probeStreamRange(
    String url,
    Map<String, String> headers, {
    int knownContentLength = 0,
  }) async {
    try {
      final resp = await dio.get<ResponseBody>(
        url,
        options: Options(
          responseType: ResponseType.stream,
          sendTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 4),
          headers: {
            ...headers,
            'Range': 'bytes=0-0',
          },
          validateStatus: (s) => s == 200 || s == 206,
        ),
      );
      unawaited(resp.data?.stream.listen((_) {}).cancel().catchError((_) {}));
      var totalBytes = 0;
      final contentRange = resp.headers.value('content-range');
      if (contentRange != null) {
        final slashIdx = contentRange.lastIndexOf('/');
        if (slashIdx != -1) {
          totalBytes =
              int.tryParse(contentRange.substring(slashIdx + 1).trim()) ?? 0;
        }
      }
      if (totalBytes <= 0) {
        totalBytes =
            int.tryParse(resp.headers.value(Headers.contentLengthHeader) ?? '') ??
                knownContentLength;
      }

      // YouTube frequently allows bytes 0..1,048,575 (1 MiB) and returns 403
      // beyond 1 MiB when a PO token is missing. Verify 1 byte past 1 MiB.
      final effectiveTotal =
          knownContentLength > 0 ? knownContentLength : totalBytes;
      if (effectiveTotal > 1048576) {
        final probeOffset = effectiveTotal > 1572864 ? 1572864 : 1048576;
        try {
          final past1MbResp = await dio.get<ResponseBody>(
            url,
            options: Options(
              responseType: ResponseType.stream,
              sendTimeout: const Duration(seconds: 4),
              receiveTimeout: const Duration(seconds: 4),
              headers: {
                ...headers,
                'Range': 'bytes=$probeOffset-$probeOffset',
              },
              validateStatus: (s) => s == 200 || s == 206,
            ),
          );
          unawaited(
            past1MbResp.data?.stream.listen((_) {}).cancel().catchError((_) {}),
          );
        } catch (_) {
          return (ok: false, totalBytes: totalBytes, blockedPast1Mb: true);
        }
      }

      return (ok: true, totalBytes: totalBytes, blockedPast1Mb: false);
    } catch (_) {
      return (ok: false, totalBytes: 0, blockedPast1Mb: false);
    }
  }

  static Map<String, String> _headersForClient(YoutubeApiClient client) {
    final map = <String, String>{};
    for (final entry in client.headers.entries) {
      map[entry.key] = entry.value.toString();
    }
    final clientUa =
        (client.payload['context'] as Map?)?['client']?['userAgent']?.toString();
    if (clientUa != null && clientUa.isNotEmpty) {
      map['User-Agent'] = clientUa;
    }
    return map;
  }

  static StreamInfo? _pickBestStream(StreamManifest manifest) {
    final nativeAac = manifest.audioOnly
        .where(
          (s) =>
              s.container == StreamContainer.mp4 &&
              !s.audioCodec.toLowerCase().contains('opus'),
        )
        .toList();
    if (nativeAac.isNotEmpty) {
      nativeAac.sort((a, b) => b.bitrate.compareTo(a.bitrate));
      return nativeAac.first;
    }
    if (manifest.audioOnly.isNotEmpty) {
      return manifest.audioOnly.withHighestBitrate();
    }
    if (manifest.muxed.isNotEmpty) {
      return manifest.muxed.withHighestBitrate();
    }
    if (manifest.hls.isNotEmpty) {
      final hlsAudio = manifest.hls.whereType<HlsAudioStreamInfo>().toList();
      if (hlsAudio.isNotEmpty) {
        hlsAudio.sort((a, b) => b.bitrate.compareTo(a.bitrate));
        return hlsAudio.first;
      }
      return manifest.hls.first;
    }
    return null;
  }
}

/// Primary strategy: YouTube Android client contexts (`androidLatest` + `androidSdkless` + `androidVrLatest` + `android`).
/// Android client contexts typically avoid Web PO-token requirements and signature ciphers.
class AndroidClientStrategy implements ExtractionStrategy {
  AndroidClientStrategy({
    required YoutubeExplode Function() youtubeFactory,
    required Dio dio,
  }) : _helper = _ClientContextExtractor(
          strategyName: 'AndroidClientStrategy',
          clients: [
            OxYoutubeClients.androidLatest,
            YoutubeApiClient.androidSdkless,
            OxYoutubeClients.androidVrLatest,
            YoutubeApiClient.android,
          ],
          youtubeFactory: youtubeFactory,
          dio: dio,
        );

  final _ClientContextExtractor _helper;

  @override
  String get name => 'AndroidClientStrategy';

  @override
  Future<ResolvedStream?> tryExtract(String videoId) =>
      _helper.extractFromClients(videoId);
}

/// Secondary strategy: YouTube iOS / Apple client contexts (`iosProducer`, `visionOs`, `iosLatest`, `ios`).
/// iOS/Apple player endpoints are throttled and broken independently of Android contexts.
class IosClientStrategy implements ExtractionStrategy {
  IosClientStrategy({
    required YoutubeExplode Function() youtubeFactory,
    required Dio dio,
  }) : _helper = _ClientContextExtractor(
          strategyName: 'IosClientStrategy',
          clients: [
            OxYoutubeClients.iosProducer,
            OxYoutubeClients.visionOs,
            OxYoutubeClients.iosLatest,
            YoutubeApiClient.ios,
          ],
          youtubeFactory: youtubeFactory,
          dio: dio,
        );

  final _ClientContextExtractor _helper;

  @override
  String get name => 'IosClientStrategy';

  @override
  Future<ResolvedStream?> tryExtract(String videoId) =>
      _helper.extractFromClients(videoId);
}

/// Additional client contexts (`visionOs`, `androidVrLatest`, `tv`, `safari`, `mweb`)
/// tried with session `visitorData` enrichment when primary attempts fail.
class AuxiliaryClientsStrategy implements ExtractionStrategy {
  AuxiliaryClientsStrategy({
    required YoutubeExplode Function() youtubeFactory,
    required Dio dio,
  }) : _helper = _ClientContextExtractor(
          strategyName: 'AuxiliaryClientsStrategy',
          clients: [
            OxYoutubeClients.visionOs,
            OxYoutubeClients.androidVrLatest,
            YoutubeApiClient.tv,
            YoutubeApiClient.safari,
            YoutubeApiClient.mweb,
          ],
          youtubeFactory: youtubeFactory,
          dio: dio,
          allowWatchPageFallback: true,
          attachVisitorData: true,
        );

  final _ClientContextExtractor _helper;

  @override
  String get name => 'AuxiliaryClientsStrategy';

  @override
  Future<ResolvedStream?> tryExtract(String videoId) =>
      _helper.extractFromClients(videoId);
}

/// Quaternary strategy: cached / remote JSON extractor config (`extractor_config.json`)
/// allowing updated client context payloads to be delivered without an app update.
class RemoteConfigClientStrategy implements ExtractionStrategy {
  RemoteConfigClientStrategy({
    required this.youtubeFactory,
    required this.dio,
    this.configUrl = OxConstants.remoteExtractorConfigUrl,
    Future<Directory> Function()? cacheDirProvider,
  }) : _cacheDirProvider = cacheDirProvider ?? getTemporaryDirectory;

  final YoutubeExplode Function() youtubeFactory;
  final Dio dio;
  final String configUrl;
  final Future<Directory> Function() _cacheDirProvider;

  List<YoutubeApiClient>? _memoryClients;

  @override
  String get name => 'RemoteConfigClientStrategy';

  @override
  Future<ResolvedStream?> tryExtract(String videoId) async {
    final clients = await _loadClients();
    if (clients.isEmpty) return null;

    final helper = _ClientContextExtractor(
      strategyName: name,
      clients: clients,
      youtubeFactory: youtubeFactory,
      dio: dio,
    );
    return helper.extractFromClients(videoId);
  }

  Future<List<YoutubeApiClient>> _loadClients() async {
    if (_memoryClients != null) return _memoryClients!;

    String? rawJson;
    File? cacheFile;

    try {
      final dir = await _cacheDirProvider();
      cacheFile = File(p.join(dir.path, 'ox_extractor_config.json'));
      if (await cacheFile.exists()) {
        rawJson = await cacheFile.readAsString();
      }
    } catch (_) {
      // Ignore cache read failure.
    }

    if (configUrl.isNotEmpty) {
      try {
        final res = await dio.get<String>(
          configUrl,
          options: Options(
            receiveTimeout: const Duration(seconds: 4),
            sendTimeout: const Duration(seconds: 4),
            responseType: ResponseType.plain,
            validateStatus: (s) => s != null && s < 400,
          ),
        );
        final body = res.data;
        if (body != null && body.trim().isNotEmpty) {
          rawJson = body;
          if (cacheFile != null) {
            unawaited(cacheFile.writeAsString(body).catchError((_) => cacheFile!));
          }
        }
      } catch (_) {
        // Offline or unconfigured URL: seamlessly fall back to cached config if present.
      }
    }

    if (rawJson == null || rawJson.trim().isEmpty) {
      return const [];
    }

    final parsed = _parseClients(rawJson);
    _memoryClients = parsed;
    return parsed;
  }

  static List<YoutubeApiClient> _parseClients(String rawJson) {
    try {
      final decoded = json.decode(rawJson);
      if (decoded is! Map<String, dynamic>) return const [];
      final rawClients = decoded['clients'];
      if (rawClients is! List) return const [];

      final out = <YoutubeApiClient>[];
      for (final item in rawClients) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        final apiUrl = map['apiUrl']?.toString();
        final payload = map['payload'];
        if (apiUrl == null ||
            apiUrl.isEmpty ||
            payload is! Map<String, dynamic>) {
          continue;
        }
        final headers = map['headers'] is Map
            ? Map<String, dynamic>.from(map['headers'] as Map)
            : const <String, dynamic>{};
        out.add(YoutubeApiClient(payload, apiUrl, headers: headers));
      }
      return out;
    } catch (_) {
      return const [];
    }
  }
}

typedef ProcessRunFn = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// Tertiary stub strategy: bundled `yt-dlp` binary invocation via `Process.run`.
///
/// TODO(ox): Decide whether to ship a platform `yt-dlp` binary:
/// - **Android**: Bundling native executables requires packaging under `jniLibs`
///   with a Python/Chaquopy runtime (SELinux blocks running arbitrary binaries
///   from writable app directories on API 29+) and increases APK size.
/// - **iOS**: App Store Review Guidelines restrict bundled third-party media
///   extraction executables; recommended to scope any `yt-dlp` bundling to
///   Android-only or rely on Dart-native strategies + remote config updates.
class YtDlpBinaryStrategy implements ExtractionStrategy {
  YtDlpBinaryStrategy({
    this.binaryPath,
    ProcessRunFn? processRun,
  }) : _processRun = processRun ?? Process.run;

  final String? binaryPath;
  final ProcessRunFn _processRun;

  @override
  String get name => 'YtDlpBinaryStrategy';

  @override
  Future<ResolvedStream?> tryExtract(String videoId) async {
    final exe = binaryPath?.trim();
    if (exe == null || exe.isEmpty) {
      // Intentionally stubbed until binary bundling decision is confirmed.
      return null;
    }

    // Android-only by default to respect stricter iOS App Store executable policies.
    if (!Platform.isAndroid && binaryPath == null) {
      return null;
    }

    try {
      final result = await _processRun(
        exe,
        [
          '-j',
          '--no-playlist',
          '--no-warnings',
          '-f',
          'bestaudio[ext=m4a]/bestaudio',
          'https://www.youtube.com/watch?v=$videoId',
        ],
      );
      if (result.exitCode != 0) return null;

      final stdoutText = result.stdout?.toString().trim();
      if (stdoutText == null || stdoutText.isEmpty) return null;

      final firstLine = stdoutText.split('\n').first.trim();
      final decoded = json.decode(firstLine);
      if (decoded is! Map<String, dynamic>) return null;

      final urlStr = decoded['url']?.toString();
      if (urlStr == null || urlStr.isEmpty) return null;

      final headers = <String, String>{};
      final rawHeaders = decoded['http_headers'];
      if (rawHeaders is Map) {
        for (final entry in rawHeaders.entries) {
          if (entry.value != null) {
            headers[entry.key.toString()] = entry.value.toString();
          }
        }
      }

      return ResolvedStream(
        videoId: videoId,
        url: Uri.parse(urlStr),
        strategyName: name,
        containerName: (decoded['ext']?.toString() ?? 'm4a').toLowerCase(),
        audioCodec: (decoded['acodec']?.toString() ?? '').toLowerCase(),
        isAudioOnly: true,
        totalBytes: (decoded['filesize'] as num?)?.toInt() ??
            (decoded['filesize_approx'] as num?)?.toInt() ??
            0,
        headers: headers,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Multi-strategy chain-of-responsibility YouTube audio extractor.
///
/// Executes strategies in order (with a per-strategy timeout) and logs the
/// strategy that succeeded so maintainers know which client layer handles most
/// real-world traffic.
class YouTubeExtractor {
  YouTubeExtractor({
    List<ExtractionStrategy>? strategies,
    Dio? dio,
    YoutubeExplode Function()? youtubeFactory,
    this.strategyTimeout = const Duration(seconds: 20),
    this.configUrl = OxConstants.remoteExtractorConfigUrl,
    Future<Directory> Function()? cacheDirProvider,
  }) : strategies = strategies ??
            _buildDefaultStrategies(
              dio: dio ??
                  Dio(
                    BaseOptions(
                      connectTimeout: const Duration(seconds: 10),
                      receiveTimeout: const Duration(seconds: 12),
                    ),
                  ),
              youtubeFactory: youtubeFactory ?? YoutubeExplode.new,
              configUrl: configUrl,
              cacheDirProvider: cacheDirProvider,
            );

  static const String defaultUnavailableMessage =
      "Couldn't extract audio — this source may be temporarily unavailable";

  final List<ExtractionStrategy> strategies;
  final Duration strategyTimeout;
  final String configUrl;

  String? _lastSucceededStrategy;
  String? get lastSucceededStrategy => _lastSucceededStrategy;

  static List<ExtractionStrategy> _buildDefaultStrategies({
    required Dio dio,
    required YoutubeExplode Function() youtubeFactory,
    required String configUrl,
    Future<Directory> Function()? cacheDirProvider,
  }) {
    return [
      AndroidClientStrategy(youtubeFactory: youtubeFactory, dio: dio),
      IosClientStrategy(youtubeFactory: youtubeFactory, dio: dio),
      YtDlpBinaryStrategy(), // TODO: enable once Android/iOS binary decision is confirmed.
      AuxiliaryClientsStrategy(youtubeFactory: youtubeFactory, dio: dio),
      RemoteConfigClientStrategy(
        youtubeFactory: youtubeFactory,
        dio: dio,
        configUrl: configUrl,
        cacheDirProvider: cacheDirProvider,
      ),
    ];
  }

  /// Resolves the first working stream across [strategies].
  Future<ResolvedStream> extract(String videoId) async {
    return extractAndConsume<ResolvedStream>(
      videoId,
      (stream) async => stream,
    );
  }

  /// Tries each strategy in order and passes its resolved stream to [consumer].
  /// If either extraction or [consumer] fails (e.g. HTTP 403 when opening the
  /// stream), falls through to the remaining strategies unless [shouldAbort]
  /// signals cancellation.
  Future<T> extractAndConsume<T>(
    String videoId,
    Future<T> Function(ResolvedStream stream) consumer, {
    bool Function(Object error)? shouldAbort,
  }) async {
    final attempts = <String>[];

    for (final strategy in strategies) {
      try {
        final resolved =
            await strategy.tryExtract(videoId).timeout(strategyTimeout);
        if (resolved == null) {
          attempts.add('${strategy.name}: null');
          continue;
        }
        final result = await consumer(resolved);
        _lastSucceededStrategy = resolved.strategyName;
        debugPrint(
          '[YouTubeExtractor] "${resolved.strategyName}" succeeded for $videoId',
        );
        return result;
      } catch (e) {
        if (shouldAbort != null && shouldAbort(e)) rethrow;
        attempts.add('${strategy.name}: $e');
        debugPrint(
          '[YouTubeExtractor] "${strategy.name}" failed for $videoId: $e',
        );
      }
    }

    throw ExtractionFailedException(
      defaultUnavailableMessage,
      attempts: attempts,
    );
  }
}
