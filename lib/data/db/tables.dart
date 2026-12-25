import 'package:drift/drift.dart';

@DataClassName('SongRow')
class Songs extends Table {
  TextColumn get id => text()();
  TextColumn get filePath => text()();
  TextColumn get title => text()();
  TextColumn get artist => text()();
  TextColumn get album => text().nullable()();
  IntColumn get durationMs => integer()();
  TextColumn get artworkPath => text().nullable()();
  TextColumn get sourceUrl => text().nullable()();
  IntColumn get deviceAudioId => integer().nullable()();
  DateTimeColumn get addedAt => dateTime()();
  IntColumn get playCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get lastPlayedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('PlaylistRow')
class Playlists extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get customCoverPath => text().nullable()();
  BoolColumn get shuffleEnabled =>
      boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('PlaylistTrackRow')
class PlaylistTracks extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get playlistId => text()();
  TextColumn get songId => text()();
  IntColumn get position => integer()();
}

@DataClassName('DownloadTaskRow')
class DownloadTasks extends Table {
  TextColumn get id => text()();
  TextColumn get sourceUrl => text()();
  TextColumn get title => text()();
  TextColumn get artist => text().nullable()();
  TextColumn get thumbnailUrl => text().nullable()();
  IntColumn get durationMs => integer().nullable()();
  TextColumn get status => text()();
  RealColumn get progress => real().withDefault(const Constant(0.0))();
  TextColumn get errorMessage => text().nullable()();
  TextColumn get songId => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('PlayHistoryRow')
class PlayHistories extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get songId => text()();
  DateTimeColumn get playedAt => dateTime()();
  RealColumn get listenedFraction => real()();
}

@DataClassName('AppSettingRow')
class AppSettings extends Table {
  IntColumn get id => integer()();
  BoolColumn get hapticsEnabled => boolean().withDefault(const Constant(true))();
  BoolColumn get radialSoundEnabled =>
      boolean().withDefault(const Constant(true))();
  TextColumn get navStyle =>
      text().withDefault(const Constant('normal'))();
  BoolColumn get allSongsShuffle =>
      boolean().withDefault(const Constant(false))();
  TextColumn get lastPlayedSongId => text().nullable()();
  IntColumn get lastPlayedPositionMs =>
      integer().withDefault(const Constant(0))();
  TextColumn get lastContextId => text().nullable()();
  TextColumn get lastContextTitle => text().nullable()();
  TextColumn get lastQueueJson => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}
