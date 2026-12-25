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
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.addColumn(playlists, playlists.shuffleEnabled);
            await m.addColumn(appSettings, appSettings.navStyle);
            await m.addColumn(appSettings, appSettings.allSongsShuffle);
            await m.addColumn(appSettings, appSettings.lastContextId);
            await m.addColumn(appSettings, appSettings.lastContextTitle);
            await m.addColumn(appSettings, appSettings.lastQueueJson);
          }
        },
      );

  static QueryExecutor _openConnection() {
    return driftDatabase(name: 'ox_music');
  }
}
