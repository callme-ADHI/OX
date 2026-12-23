import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:uuid/uuid.dart';

import '../db/daos.dart';
import '../models/song.dart';

const _uuid = Uuid();

class DeviceAudioSong {
  const DeviceAudioSong({
    required this.deviceId,
    required this.song,
    this.isMp3 = true,
  });

  final int deviceId;
  final Song song;
  final bool isMp3;
}

/// Wrapper around `on_audio_query` and OS file picking for scanning
/// on-device MP3s and importing local audio files into Ox's Drift DB.
class AudioQueryService {
  AudioQueryService({OnAudioQuery? audioQuery})
      : _audioQuery = audioQuery ?? OnAudioQuery();

  final OnAudioQuery _audioQuery;

  Future<bool> hasPermission() async {
    if (kIsWeb) return false;
    try {
      if (Platform.isAndroid) {
        if (await _audioQuery.permissionsStatus()) return true;
        return await Permission.audio.isGranted;
      } else if (Platform.isIOS) {
        if (await Permission.mediaLibrary.isGranted) return true;
      }
      return await _audioQuery.permissionsStatus();
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> requestPermission() async {
    if (kIsWeb) return false;
    try {
      if (Platform.isAndroid) {
        if (await _audioQuery.checkAndRequest(retryRequest: true)) {
          return true;
        }
        return await Permission.audio.request().isGranted;
      } else if (Platform.isIOS) {
        final mediaStatus = await Permission.mediaLibrary.request();
        if (mediaStatus.isGranted) return true;
      }
      return await _audioQuery.checkAndRequest(retryRequest: true);
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<List<DeviceAudioSong>> scanDeviceSongs() async {
    final granted = await hasPermission();
    if (!granted) {
      return const [];
    }

    try {
      final rawSongs = await _audioQuery.querySongs(
        sortType: SongSortType.TITLE,
        orderType: OrderType.ASC_OR_SMALLER,
        uriType: UriType.EXTERNAL,
        ignoreCase: true,
      );

      final result = <DeviceAudioSong>[];
      for (final m in rawSongs) {
        final ext = m.fileExtension.toLowerCase();
        final isAudio = ext == 'mp3' || (m.isMusic ?? false);
        final durationMs = m.duration ?? 0;
        if (!isAudio || m.data.isEmpty || durationMs < 1000) {
          continue;
        }
        final rawArtist = (m.artist ?? '').trim();
        final artist =
            (rawArtist.isEmpty || rawArtist.toLowerCase() == '<unknown>')
                ? 'Unknown Artist'
                : rawArtist;
        final title = m.title.trim().isNotEmpty
            ? m.title.trim()
            : m.displayNameWOExt.trim();

        final song = Song(
          id: 'dev_${m.id}',
          filePath: m.data,
          title: title.isEmpty ? 'Untitled Track' : title,
          artist: artist,
          album: m.album,
          duration: Duration(milliseconds: durationMs),
          deviceAudioId: m.id,
          addedAt: m.dateAdded != null
              ? DateTime.fromMillisecondsSinceEpoch(m.dateAdded! * 1000)
              : DateTime.now(),
        );

        result.add(
          DeviceAudioSong(
            deviceId: m.id,
            song: song,
            isMp3: ext == 'mp3',
          ),
        );
      }
      return result;
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  Future<Uint8List?> queryArtworkBytes(int deviceSongId) async {
    try {
      return await _audioQuery.queryArtwork(
        deviceSongId,
        ArtworkType.AUDIO,
        format: ArtworkFormat.JPEG,
        size: 512,
        quality: 90,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Imports a scanned device audio track into Ox's local database,
  /// caching embedded artwork to app storage when available.
  Future<Song> importDeviceSong(DeviceAudioSong item, SongDao songDao) async {
    String? artworkPath;
    final bytes = await queryArtworkBytes(item.deviceId);
    if (bytes != null && bytes.isNotEmpty) {
      final docsDir = await getApplicationDocumentsDirectory();
      final artDir = Directory(p.join(docsDir.path, 'ox_artwork'));
      if (!await artDir.exists()) {
        await artDir.create(recursive: true);
      }
      final artFile = File(p.join(artDir.path, 'dev_${item.deviceId}.jpg'));
      await artFile.writeAsBytes(bytes, flush: true);
      artworkPath = artFile.path;
    }

    final toInsert = item.song.copyWith(
      id: _uuid.v4(),
      artworkPath: artworkPath,
      addedAt: DateTime.now(),
    );
    return songDao.upsertSong(toInsert);
  }

  /// Lets the user pick one or more audio files via the platform file picker
  /// and inserts them into Ox's library DB.
  Future<List<Song>> pickAndImportAudioFiles(SongDao songDao) async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.audio,
      );
      if (files.isEmpty) return const [];

      final docsDir = await getApplicationDocumentsDirectory();
      final audioDir = Directory(p.join(docsDir.path, 'ox_audio'));
      if (!await audioDir.exists()) {
        await audioDir.create(recursive: true);
      }

      final imported = <Song>[];
      for (final file in files) {
        final srcPath = file.path;
        if (srcPath == null || srcPath.isEmpty) continue;
        final sourceFile = File(srcPath);
        if (!await sourceFile.exists()) continue;

        final ext = p.extension(srcPath).isEmpty ? '.mp3' : p.extension(srcPath);
        final rawName = p.basenameWithoutExtension(srcPath);
        final parsed = parseArtistAndTitle(rawName, 'Local File');
        final safeName = rawName
            .replaceAll(RegExp(r'[\\/:*?"<>|#?\s]+'), '_')
            .replaceAll(RegExp(r'^_+|_+$'), '');
        final id = _uuid.v4();
        final destPath = p.join(
          audioDir.path,
          '${id}_${safeName.isEmpty ? 'track' : safeName}$ext',
        );
        await sourceFile.copy(destPath);

        final song = Song(
          id: id,
          filePath: destPath,
          title: parsed.title,
          artist: parsed.artist,
          duration: Duration.zero,
          addedAt: DateTime.now(),
        );
        imported.add(await songDao.upsertSong(song));
      }
      return imported;
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }
}

/// Parses `"Artist - Title"` when present, falling back to [fallbackArtist].
({String artist, String title}) parseArtistAndTitle(
  String rawTitle,
  String fallbackArtist,
) {
  final cleaned = rawTitle.trim();
  const separator = ' - ';
  final idx = cleaned.indexOf(separator);
  if (idx > 0 && idx < cleaned.length - separator.length) {
    final left = cleaned.substring(0, idx).trim();
    final right = cleaned.substring(idx + separator.length).trim();
    if (left.isNotEmpty && right.isNotEmpty) {
      return (artist: left, title: right);
    }
  }
  return (
    artist: fallbackArtist.trim().isEmpty ? 'Unknown Artist' : fallbackArtist.trim(),
    title: cleaned.isEmpty ? 'Untitled Track' : cleaned,
  );
}
