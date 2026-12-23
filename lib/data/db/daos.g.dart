// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'daos.dart';

// ignore_for_file: type=lint
mixin _$SongDaoMixin on DatabaseAccessor<OxDatabase> {
  $SongsTable get songs => attachedDatabase.songs;
  $PlaylistTracksTable get playlistTracks => attachedDatabase.playlistTracks;
  $PlayHistoriesTable get playHistories => attachedDatabase.playHistories;
  $AppSettingsTable get appSettings => attachedDatabase.appSettings;
  SongDaoManager get managers => SongDaoManager(this);
}

class SongDaoManager {
  final _$SongDaoMixin _db;
  SongDaoManager(this._db);
  $$SongsTableTableManager get songs =>
      $$SongsTableTableManager(_db.attachedDatabase, _db.songs);
  $$PlaylistTracksTableTableManager get playlistTracks =>
      $$PlaylistTracksTableTableManager(
        _db.attachedDatabase,
        _db.playlistTracks,
      );
  $$PlayHistoriesTableTableManager get playHistories =>
      $$PlayHistoriesTableTableManager(_db.attachedDatabase, _db.playHistories);
  $$AppSettingsTableTableManager get appSettings =>
      $$AppSettingsTableTableManager(_db.attachedDatabase, _db.appSettings);
}

mixin _$PlaylistDaoMixin on DatabaseAccessor<OxDatabase> {
  $PlaylistsTable get playlists => attachedDatabase.playlists;
  $PlaylistTracksTable get playlistTracks => attachedDatabase.playlistTracks;
  PlaylistDaoManager get managers => PlaylistDaoManager(this);
}

class PlaylistDaoManager {
  final _$PlaylistDaoMixin _db;
  PlaylistDaoManager(this._db);
  $$PlaylistsTableTableManager get playlists =>
      $$PlaylistsTableTableManager(_db.attachedDatabase, _db.playlists);
  $$PlaylistTracksTableTableManager get playlistTracks =>
      $$PlaylistTracksTableTableManager(
        _db.attachedDatabase,
        _db.playlistTracks,
      );
}

mixin _$DownloadDaoMixin on DatabaseAccessor<OxDatabase> {
  $DownloadTasksTable get downloadTasks => attachedDatabase.downloadTasks;
  DownloadDaoManager get managers => DownloadDaoManager(this);
}

class DownloadDaoManager {
  final _$DownloadDaoMixin _db;
  DownloadDaoManager(this._db);
  $$DownloadTasksTableTableManager get downloadTasks =>
      $$DownloadTasksTableTableManager(_db.attachedDatabase, _db.downloadTasks);
}

mixin _$ProfileDaoMixin on DatabaseAccessor<OxDatabase> {
  $AppSettingsTable get appSettings => attachedDatabase.appSettings;
  ProfileDaoManager get managers => ProfileDaoManager(this);
}

class ProfileDaoManager {
  final _$ProfileDaoMixin _db;
  ProfileDaoManager(this._db);
  $$AppSettingsTableTableManager get appSettings =>
      $$AppSettingsTableTableManager(_db.attachedDatabase, _db.appSettings);
}
