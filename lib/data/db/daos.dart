import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../models/app_profile.dart';
import '../models/download_task.dart';
import '../models/playlist.dart';
import '../models/song.dart';
import 'ox_database.dart';
import 'tables.dart';

part 'daos.g.dart';

const _uuid = Uuid();

@DriftAccessor(tables: [Songs, PlaylistTracks, PlayHistories, AppSettings])
class SongDao extends DatabaseAccessor<OxDatabase> with _$SongDaoMixin {
  SongDao(super.db);

  Song _mapRow(SongRow row) {
    return Song(
      id: row.id,
      filePath: row.filePath,
      title: row.title,
      artist: row.artist,
      album: row.album,
      duration: Duration(milliseconds: row.durationMs),
      artworkPath: row.artworkPath,
      sourceUrl: row.sourceUrl,
      deviceAudioId: row.deviceAudioId,
      addedAt: row.addedAt,
      playCount: row.playCount,
      lastPlayedAt: row.lastPlayedAt,
    );
  }

  Stream<List<Song>> watchAllSongs() {
    return (select(songs)
          ..orderBy([
            (t) => OrderingTerm.asc(t.title.lower()),
            (t) => OrderingTerm.desc(t.addedAt),
          ]))
        .watch()
        .map((rows) => rows.map(_mapRow).toList());
  }

  Stream<List<Song>> watchFrequentlyPlayed({int limit = 15}) {
    return (select(songs)
          ..where((t) => t.playCount.isBiggerThanValue(0))
          ..orderBy([
            (t) => OrderingTerm.desc(t.playCount),
            (t) => OrderingTerm.desc(t.lastPlayedAt),
          ])
          ..limit(limit))
        .watch()
        .map((rows) => rows.map(_mapRow).toList());
  }

  Future<Song?> getSongById(String id) async {
    final row =
        await (select(songs)..where((t) => t.id.equals(id))).getSingleOrNull();
    return row == null ? null : _mapRow(row);
  }

  Future<Song?> getSongByFilePath(String path) async {
    final row = await (select(songs)..where((t) => t.filePath.equals(path)))
        .getSingleOrNull();
    return row == null ? null : _mapRow(row);
  }

  Future<Song?> getSongByDeviceAudioId(int deviceAudioId) async {
    final row = await (select(songs)
          ..where((t) => t.deviceAudioId.equals(deviceAudioId)))
        .getSingleOrNull();
    return row == null ? null : _mapRow(row);
  }

  Future<Song> upsertSong(Song song) async {
    final existingByPath = await getSongByFilePath(song.filePath);
    if (existingByPath != null && existingByPath.id != song.id) {
      return existingByPath;
    }
    if (song.deviceAudioId != null) {
      final existingByDevice =
          await getSongByDeviceAudioId(song.deviceAudioId!);
      if (existingByDevice != null && existingByDevice.id != song.id) {
        return existingByDevice;
      }
    }

    await into(songs).insertOnConflictUpdate(
      SongsCompanion(
        id: Value(song.id),
        filePath: Value(song.filePath),
        title: Value(song.title),
        artist: Value(song.artist),
        album: Value(song.album),
        durationMs: Value(song.duration.inMilliseconds),
        artworkPath: Value(song.artworkPath),
        sourceUrl: Value(song.sourceUrl),
        deviceAudioId: Value(song.deviceAudioId),
        addedAt: Value(song.addedAt),
        playCount: Value(song.playCount),
        lastPlayedAt: Value(song.lastPlayedAt),
      ),
    );
    return song;
  }

  Future<void> updateSongDuration(String songId, Duration duration) async {
    if (duration <= Duration.zero) return;
    await (update(songs)..where((t) => t.id.equals(songId))).write(
      SongsCompanion(durationMs: Value(duration.inMilliseconds)),
    );
  }

  Future<Song?> updateSongMetadata(
    String songId, {
    required String title,
    required String artist,
    String? album,
  }) async {
    final cleanTitle = title.trim();
    final cleanArtist = artist.trim();
    final cleanAlbum = album?.trim();
    if (cleanTitle.isEmpty) return getSongById(songId);

    await (update(songs)..where((t) => t.id.equals(songId))).write(
      SongsCompanion(
        title: Value(cleanTitle),
        artist: Value(cleanArtist.isEmpty ? 'Unknown Artist' : cleanArtist),
        album: Value(cleanAlbum == null || cleanAlbum.isEmpty ? null : cleanAlbum),
      ),
    );
    return getSongById(songId);
  }

  Future<void> deleteSong(
    String id, {
    bool deleteManagedFile = false,
  }) async {
    await deleteSongs([id], deleteManagedFiles: deleteManagedFile);
  }

  Future<void> deleteSongs(
    List<String> ids, {
    bool deleteManagedFiles = false,
  }) async {
    final uniqueIds = ids.where((id) => id.isNotEmpty).toSet().toList();
    if (uniqueIds.isEmpty) return;

    List<SongRow> doomedRows = const [];
    if (deleteManagedFiles) {
      doomedRows =
          await (select(songs)..where((t) => t.id.isIn(uniqueIds))).get();
    }

    await transaction(() async {
      await (delete(songs)..where((t) => t.id.isIn(uniqueIds))).go();
      await (delete(playlistTracks)..where((t) => t.songId.isIn(uniqueIds)))
          .go();
      await (delete(playHistories)..where((t) => t.songId.isIn(uniqueIds))).go();
      await (update(appSettings)
            ..where((t) => t.lastPlayedSongId.isIn(uniqueIds)))
          .write(
        const AppSettingsCompanion(
          lastPlayedSongId: Value(null),
          lastPlayedPositionMs: Value(0),
        ),
      );
    });

    if (deleteManagedFiles) {
      for (final row in doomedRows) {
        final audioPath = row.filePath;
        if (audioPath.isNotEmpty &&
            p.split(audioPath).contains('ox_audio')) {
          try {
            final f = File(audioPath);
            if (await f.exists()) {
              await f.delete();
            }
          } catch (_) {
            // Best-effort cleanup of app-owned audio file.
          }
        }
        final artPath = row.artworkPath;
        if (artPath != null &&
            artPath.isNotEmpty &&
            p.split(artPath).contains('ox_artwork')) {
          try {
            final f = File(artPath);
            if (await f.exists()) {
              await f.delete();
            }
          } catch (_) {}
        }
      }
    }
  }

  Future<void> recordPlay(String songId, double listenedFraction) async {
    final now = DateTime.now();
    await transaction(() async {
      final existing = await (select(songs)..where((t) => t.id.equals(songId)))
          .getSingleOrNull();
      if (existing == null) return;
      await (update(songs)..where((t) => t.id.equals(songId))).write(
        SongsCompanion(
          playCount: Value(existing.playCount + 1),
          lastPlayedAt: Value(now),
        ),
      );
      await into(playHistories).insert(
        PlayHistoriesCompanion.insert(
          songId: songId,
          playedAt: now,
          listenedFraction: listenedFraction,
        ),
      );
    });
  }
}

@DriftAccessor(tables: [Playlists, PlaylistTracks])
class PlaylistDao extends DatabaseAccessor<OxDatabase> with _$PlaylistDaoMixin {
  PlaylistDao(super.db);

  Stream<List<Playlist>> watchAllPlaylists() {
    final query = customSelect(
      '''
      SELECT p.id AS p_id,
             p.name AS p_name,
             p.custom_cover_path AS p_cover,
             p.shuffle_enabled AS p_shuffle,
             p.created_at AS p_created,
             pt.song_id AS pt_song_id
      FROM playlists p
      LEFT JOIN playlist_tracks pt ON pt.playlist_id = p.id
      ORDER BY p.created_at DESC, pt.position ASC
      ''',
      readsFrom: {playlists, playlistTracks},
    );

    return query.watch().map((rows) {
      final map = <String, _PlaylistAccumulator>{};
      for (final row in rows) {
        final pid = row.read<String>('p_id');
        final acc = map.putIfAbsent(
          pid,
          () => _PlaylistAccumulator(
            id: pid,
            name: row.read<String>('p_name'),
            customCoverPath: row.readNullable<String>('p_cover'),
            shuffleEnabled: row.read<bool>('p_shuffle'),
            createdAt: row.read<DateTime>('p_created'),
          ),
        );
        final songId = row.readNullable<String>('pt_song_id');
        if (songId != null) {
          acc.songIds.add(songId);
        }
      }
      return map.values.map((a) => a.toModel()).toList();
    });
  }

  Stream<Playlist?> watchPlaylist(String playlistId) {
    return watchAllPlaylists().map((list) {
      for (final p in list) {
        if (p.id == playlistId) return p;
      }
      return null;
    });
  }

  Future<Playlist> createPlaylist(
    String name, {
    List<String> initialSongIds = const [],
  }) async {
    final id = _uuid.v4();
    final now = DateTime.now();
    final uniqueSongIds = <String>[];
    final seen = <String>{};
    for (final sid in initialSongIds) {
      if (sid.isNotEmpty && seen.add(sid)) {
        uniqueSongIds.add(sid);
      }
    }

    await transaction(() async {
      await into(playlists).insert(
        PlaylistsCompanion.insert(
          id: id,
          name: name.trim(),
          createdAt: now,
        ),
      );
      for (var i = 0; i < uniqueSongIds.length; i++) {
        await into(playlistTracks).insert(
          PlaylistTracksCompanion.insert(
            playlistId: id,
            songId: uniqueSongIds[i],
            position: i,
          ),
        );
      }
    });
    return Playlist(
      id: id,
      name: name.trim(),
      songIds: uniqueSongIds,
      createdAt: now,
    );
  }

  Future<Playlist?> duplicatePlaylist(
    String sourcePlaylistId,
    String newName,
  ) async {
    final existing = await (select(playlistTracks)
          ..where((t) => t.playlistId.equals(sourcePlaylistId))
          ..orderBy([(t) => OrderingTerm.asc(t.position)]))
        .get();
    final cleanName = newName.trim();
    if (cleanName.isEmpty) return null;
    return createPlaylist(
      cleanName,
      initialSongIds: existing.map((e) => e.songId).toList(),
    );
  }

  Future<void> renamePlaylist(String id, String name) async {
    await (update(playlists)..where((t) => t.id.equals(id)))
        .write(PlaylistsCompanion(name: Value(name.trim())));
  }

  Future<void> setCustomCover(String id, String? path) async {
    await (update(playlists)..where((t) => t.id.equals(id)))
        .write(PlaylistsCompanion(customCoverPath: Value(path)));
  }

  Future<void> deletePlaylist(String id) async {
    await transaction(() async {
      await (delete(playlistTracks)..where((t) => t.playlistId.equals(id)))
          .go();
      await (delete(playlists)..where((t) => t.id.equals(id))).go();
    });
  }

  Future<bool> addSongToPlaylist(String playlistId, String songId) async {
    final count = await addSongsToPlaylist(playlistId, [songId]);
    return count > 0;
  }

  /// Batch-adds [songIds] to [playlistId] in a single transaction, preserving
  /// input order and skipping songs already present. Returns count added.
  Future<int> addSongsToPlaylist(
    String playlistId,
    List<String> songIds,
  ) async {
    if (songIds.isEmpty) return 0;
    return transaction(() async {
      final existing = await (select(playlistTracks)
            ..where((t) => t.playlistId.equals(playlistId))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();
      final present = existing.map((e) => e.songId).toSet();
      var nextPosition = existing.length;
      var added = 0;

      for (final songId in songIds) {
        if (songId.isEmpty || !present.add(songId)) continue;
        await into(playlistTracks).insert(
          PlaylistTracksCompanion.insert(
            playlistId: playlistId,
            songId: songId,
            position: nextPosition++,
          ),
        );
        added++;
      }
      return added;
    });
  }

  Future<void> removeSongAt(String playlistId, int index) async {
    await transaction(() async {
      final existing = await (select(playlistTracks)
            ..where((t) => t.playlistId.equals(playlistId))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();
      if (index < 0 || index >= existing.length) return;
      final remaining = List<PlaylistTrackRow>.from(existing)..removeAt(index);
      await (delete(playlistTracks)..where((t) => t.playlistId.equals(playlistId)))
          .go();
      for (var i = 0; i < remaining.length; i++) {
        await into(playlistTracks).insert(
          PlaylistTracksCompanion.insert(
            playlistId: playlistId,
            songId: remaining[i].songId,
            position: i,
          ),
        );
      }
    });
  }

  /// Removes all tracks in [playlistId] matching any ID in [songIds] and
  /// compacts track positions cleanly in one transaction.
  Future<int> removeSongsByIds(String playlistId, Set<String> songIds) async {
    if (songIds.isEmpty) return 0;
    return transaction(() async {
      final existing = await (select(playlistTracks)
            ..where((t) => t.playlistId.equals(playlistId))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();
      final remaining =
          existing.where((row) => !songIds.contains(row.songId)).toList();
      final removedCount = existing.length - remaining.length;
      if (removedCount <= 0) return 0;

      await (delete(playlistTracks)..where((t) => t.playlistId.equals(playlistId)))
          .go();
      for (var i = 0; i < remaining.length; i++) {
        await into(playlistTracks).insert(
          PlaylistTracksCompanion.insert(
            playlistId: playlistId,
            songId: remaining[i].songId,
            position: i,
          ),
        );
      }
      return removedCount;
    });
  }

  /// Persists a sorted track order for [playlistId].
  Future<void> sortPlaylist(
    String playlistId,
    SongSortOption sortBy,
    Map<String, Song> songsById,
  ) async {
    await transaction(() async {
      final existing = await (select(playlistTracks)
            ..where((t) => t.playlistId.equals(playlistId))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();
      if (existing.length < 2) return;

      final sorted = List<PlaylistTrackRow>.from(existing);
      sorted.sort((a, b) {
        final sa = songsById[a.songId];
        final sb = songsById[b.songId];
        if (sa == null && sb == null) return 0;
        if (sa == null) return 1;
        if (sb == null) return -1;
        return switch (sortBy) {
          SongSortOption.titleAsc =>
            sa.title.toLowerCase().compareTo(sb.title.toLowerCase()),
          SongSortOption.recentlyAdded => sb.addedAt.compareTo(sa.addedAt),
          SongSortOption.duration => sb.duration.compareTo(sa.duration),
        };
      });

      await (delete(playlistTracks)..where((t) => t.playlistId.equals(playlistId)))
          .go();
      for (var i = 0; i < sorted.length; i++) {
        await into(playlistTracks).insert(
          PlaylistTracksCompanion.insert(
            playlistId: playlistId,
            songId: sorted[i].songId,
            position: i,
          ),
        );
      }
    });
  }

  Future<void> reorderTracks(
    String playlistId,
    int oldIndex,
    int newIndex, {
    bool adjustNewIndex = true,
  }) async {
    await transaction(() async {
      final existing = await (select(playlistTracks)
            ..where((t) => t.playlistId.equals(playlistId))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();
      if (oldIndex < 0 || oldIndex >= existing.length) return;
      var targetIndex = newIndex;
      if (adjustNewIndex && targetIndex > oldIndex) {
        targetIndex -= 1;
      }
      if (targetIndex < 0 || targetIndex >= existing.length) return;

      final reordered = List<PlaylistTrackRow>.from(existing);
      final moved = reordered.removeAt(oldIndex);
      reordered.insert(targetIndex, moved);

      await (delete(playlistTracks)..where((t) => t.playlistId.equals(playlistId)))
          .go();
      for (var i = 0; i < reordered.length; i++) {
        await into(playlistTracks).insert(
          PlaylistTracksCompanion.insert(
            playlistId: playlistId,
            songId: reordered[i].songId,
            position: i,
          ),
        );
      }
    });
  }

  Future<void> setPlaylistShuffle(String id, bool enabled) async {
    await (update(playlists)..where((t) => t.id.equals(id)))
        .write(PlaylistsCompanion(shuffleEnabled: Value(enabled)));
  }
}

class _PlaylistAccumulator {
  _PlaylistAccumulator({
    required this.id,
    required this.name,
    required this.customCoverPath,
    required this.shuffleEnabled,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String? customCoverPath;
  final bool shuffleEnabled;
  final DateTime createdAt;
  final List<String> songIds = [];

  Playlist toModel() => Playlist(
        id: id,
        name: name,
        songIds: List<String>.unmodifiable(songIds),
        createdAt: createdAt,
        customCoverPath: customCoverPath,
        shuffleEnabled: shuffleEnabled,
      );
}

@DriftAccessor(tables: [DownloadTasks])
class DownloadDao extends DatabaseAccessor<OxDatabase> with _$DownloadDaoMixin {
  DownloadDao(super.db);

  DownloadTask _mapRow(DownloadTaskRow row) {
    final status = TaskStatus.values.firstWhere(
      (s) => s.name == row.status,
      orElse: () => TaskStatus.failed,
    );
    return DownloadTask(
      id: row.id,
      sourceUrl: row.sourceUrl,
      title: row.title,
      artist: row.artist,
      thumbnailUrl: row.thumbnailUrl,
      duration:
          row.durationMs == null ? null : Duration(milliseconds: row.durationMs!),
      status: status,
      progress: row.progress,
      errorMessage: row.errorMessage,
      songId: row.songId,
      createdAt: row.createdAt,
    );
  }

  Stream<List<DownloadTask>> watchAllTasks() {
    return (select(downloadTasks)
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .watch()
        .map((rows) => rows.map(_mapRow).toList());
  }

  Future<DownloadTask?> getTask(String id) async {
    final row = await (select(downloadTasks)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    return row == null ? null : _mapRow(row);
  }

  Future<void> upsertTask(DownloadTask task) async {
    await into(downloadTasks).insertOnConflictUpdate(
      DownloadTasksCompanion(
        id: Value(task.id),
        sourceUrl: Value(task.sourceUrl),
        title: Value(task.title),
        artist: Value(task.artist),
        thumbnailUrl: Value(task.thumbnailUrl),
        durationMs: Value(task.duration?.inMilliseconds),
        status: Value(task.status.name),
        progress: Value(task.progress),
        errorMessage: Value(task.errorMessage),
        songId: Value(task.songId),
        createdAt: Value(task.createdAt),
      ),
    );
  }

  Future<void> updateProgress(
    String id,
    double progress, {
    TaskStatus? status,
  }) async {
    await (update(downloadTasks)..where((t) => t.id.equals(id))).write(
      DownloadTasksCompanion(
        progress: Value(progress.clamp(0.0, 1.0)),
        status: status == null ? const Value.absent() : Value(status.name),
      ),
    );
  }

  Future<void> markCompleted(String id, String songId) async {
    await (update(downloadTasks)..where((t) => t.id.equals(id))).write(
      DownloadTasksCompanion(
        status: Value(TaskStatus.completed.name),
        progress: const Value(1.0),
        errorMessage: const Value(null),
        songId: Value(songId),
      ),
    );
  }

  Future<void> markFailed(String id, String errorMessage) async {
    await (update(downloadTasks)..where((t) => t.id.equals(id))).write(
      DownloadTasksCompanion(
        status: Value(TaskStatus.failed.name),
        errorMessage: Value(errorMessage),
      ),
    );
  }

  Future<void> markCancelled(String id) async {
    await (update(downloadTasks)..where((t) => t.id.equals(id))).write(
      DownloadTasksCompanion(
        status: Value(TaskStatus.cancelled.name),
        errorMessage: const Value('Cancelled'),
      ),
    );
  }

  Future<void> deleteTask(String id) async {
    await (delete(downloadTasks)..where((t) => t.id.equals(id))).go();
  }

  Future<void> clearHistory() async {
    await (delete(downloadTasks)
          ..where(
            (t) => t.status.isIn([
              TaskStatus.completed.name,
              TaskStatus.failed.name,
              TaskStatus.cancelled.name,
            ]),
          ))
        .go();
  }

  Future<List<DownloadTask>> getFailedTasks() async {
    final rows = await (select(downloadTasks)
          ..where((t) => t.status.equals(TaskStatus.failed.name))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .get();
    return rows.map(_mapRow).toList();
  }

  /// Marks leftover `queued`/`downloading`/`converting` tasks from prior killed
  /// app sessions as retryable failures so they never stay stuck as active.
  Future<int> failOrphanedActiveTasks() async {
    return (update(downloadTasks)
          ..where(
            (t) => t.status.isIn([
              TaskStatus.queued.name,
              TaskStatus.downloading.name,
              TaskStatus.converting.name,
            ]),
          ))
        .write(
      DownloadTasksCompanion(
        status: Value(TaskStatus.failed.name),
        errorMessage: const Value('Interrupted before completion — tap to retry'),
      ),
    );
  }
}

@DriftAccessor(tables: [AppSettings])
class ProfileDao extends DatabaseAccessor<OxDatabase> with _$ProfileDaoMixin {
  ProfileDao(super.db);

  Future<void> _ensureRow() async {
    await into(appSettings).insert(
      const AppSettingsCompanion(
        id: Value(1),
        hapticsEnabled: Value(true),
        radialSoundEnabled: Value(true),
      ),
      mode: InsertMode.insertOrIgnore,
    );
  }

  AppProfile _mapProfile(AppSettingRow? row) {
    if (row == null) return const AppProfile();
    return AppProfile(
      hapticsEnabled: row.hapticsEnabled,
      radialSoundEnabled: row.radialSoundEnabled,
      navStyle: OxNavStyle.fromStorage(row.navStyle),
      allSongsShuffle: row.allSongsShuffle,
      lastPlayedSongId: row.lastPlayedSongId,
      lastPlayedPosition: Duration(milliseconds: row.lastPlayedPositionMs),
      lastContextId: row.lastContextId,
      lastContextTitle: row.lastContextTitle,
      lastQueueJson: row.lastQueueJson,
    );
  }

  Stream<AppProfile> watchProfile() async* {
    await _ensureRow();
    yield* (select(appSettings)..where((t) => t.id.equals(1)))
        .watchSingleOrNull()
        .map(_mapProfile);
  }

  Future<AppProfile> getProfile() async {
    await _ensureRow();
    final row = await (select(appSettings)..where((t) => t.id.equals(1)))
        .getSingleOrNull();
    return _mapProfile(row);
  }

  Future<void> setHapticsEnabled(bool enabled) async {
    await _ensureRow();
    await (update(appSettings)..where((t) => t.id.equals(1))).write(
      AppSettingsCompanion(hapticsEnabled: Value(enabled)),
    );
  }

  Future<void> setRadialSoundEnabled(bool enabled) async {
    await _ensureRow();
    await (update(appSettings)..where((t) => t.id.equals(1))).write(
      AppSettingsCompanion(radialSoundEnabled: Value(enabled)),
    );
  }

  Future<void> setNavStyle(OxNavStyle style) async {
    await _ensureRow();
    await (update(appSettings)..where((t) => t.id.equals(1))).write(
      AppSettingsCompanion(navStyle: Value(style.storageKey)),
    );
  }

  Future<void> setAllSongsShuffle(bool enabled) async {
    await _ensureRow();
    await (update(appSettings)..where((t) => t.id.equals(1))).write(
      AppSettingsCompanion(allSongsShuffle: Value(enabled)),
    );
  }

  Future<void> saveLastPlayed(
    String? songId,
    Duration position, {
    String? contextId,
    String? contextTitle,
    String? queueJson,
  }) async {
    await _ensureRow();
    await (update(appSettings)..where((t) => t.id.equals(1))).write(
      AppSettingsCompanion(
        lastPlayedSongId: Value(songId),
        lastPlayedPositionMs: Value(position.inMilliseconds),
        lastContextId:
            contextId == null ? const Value.absent() : Value(contextId),
        lastContextTitle:
            contextTitle == null ? const Value.absent() : Value(contextTitle),
        lastQueueJson:
            queueJson == null ? const Value.absent() : Value(queueJson),
      ),
    );
  }
}
