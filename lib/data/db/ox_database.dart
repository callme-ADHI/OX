import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'daos.dart';
import 'tables.dart';

part 'ox_database.g.dart';

@DriftDatabase(
  tables: [
    Songs,
    Playlists,
    PlaylistTracks,
    DownloadTasks,
    PlayHistories,
    AppSettings,
  ],
  daos: [
    SongDao,
    PlaylistDao,
    DownloadDao,
    ProfileDao,
  ],
)
class OxDatabase extends _$OxDatabase {
  OxDatabase() : super(_openConnection());

  OxDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 1;

  static QueryExecutor _openConnection() {
    return driftDatabase(name: 'ox_music');
  }
}
