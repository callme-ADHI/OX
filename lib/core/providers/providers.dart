import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/daos.dart';
import '../../data/db/ox_database.dart';
import '../../data/models/app_profile.dart';
import '../../data/models/download_task.dart';
import '../../data/models/playlist.dart';
import '../../data/models/song.dart';
import '../../data/services/audio_query_service.dart';
import '../../data/services/download_service.dart';
import '../../data/services/link_resolver.dart';
import '../../data/services/player_service.dart';
import '../../data/services/youtube_extractor.dart';

// ---------------------------------------------------------------------------
// Database & DAOs
// ---------------------------------------------------------------------------

final databaseProvider = Provider<OxDatabase>((ref) {
  final db = OxDatabase();
  ref.onDispose(() {
    unawaited(db.close());
  });
  return db;
});

final songDaoProvider = Provider<SongDao>((ref) {
  return ref.watch(databaseProvider).songDao;
});

final playlistDaoProvider = Provider<PlaylistDao>((ref) {
  return ref.watch(databaseProvider).playlistDao;
});

final downloadDaoProvider = Provider<DownloadDao>((ref) {
  return ref.watch(databaseProvider).downloadDao;
});

final profileDaoProvider = Provider<ProfileDao>((ref) {
  return ref.watch(databaseProvider).profileDao;
});

// ---------------------------------------------------------------------------
// Navigation & UI State (Riverpod 3 Notifiers)
// ---------------------------------------------------------------------------

class PageIndexNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void setPage(int index) {
    if (index >= 0 && index <= 5) {
      state = index;
    }
  }
}

final pageIndexProvider = NotifierProvider<PageIndexNotifier, int>(
  PageIndexNotifier.new,
);

class NavActiveNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setActive(bool value) {
    state = value;
  }
}

final navActiveProvider = NotifierProvider<NavActiveNotifier, bool>(
  NavActiveNotifier.new,
);

class SongSortNotifier extends Notifier<SongSortOption> {
  @override
  SongSortOption build() => SongSortOption.titleAsc;

  void setSort(SongSortOption option) {
    state = option;
  }
}

final songSortProvider = NotifierProvider<SongSortNotifier, SongSortOption>(
  SongSortNotifier.new,
);

class SongSearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String query) {
    state = query;
  }

  void clear() {
    state = '';
  }
}

final songSearchQueryProvider =
    NotifierProvider<SongSearchQueryNotifier, String>(
  SongSearchQueryNotifier.new,
);

class AllSongsMultiSelectActiveNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setActive(bool value) {
    state = value;
  }
}

final allSongsMultiSelectActiveProvider =
    NotifierProvider<AllSongsMultiSelectActiveNotifier, bool>(
  AllSongsMultiSelectActiveNotifier.new,
);

// ---------------------------------------------------------------------------
// Profile & Settings
// ---------------------------------------------------------------------------

class ProfileNotifier extends Notifier<AppProfile> {
  @override
  AppProfile build() {
    final dao = ref.watch(profileDaoProvider);
    final sub = dao.watchProfile().listen((profile) {
      state = profile;
    });
    ref.onDispose(() {
      unawaited(sub.cancel());
    });
    return const AppProfile();
  }

  Future<void> setHapticsEnabled(bool enabled) async {
    state = state.copyWith(hapticsEnabled: enabled);
    await ref.read(profileDaoProvider).setHapticsEnabled(enabled);
  }

  Future<void> setRadialSoundEnabled(bool enabled) async {
    state = state.copyWith(radialSoundEnabled: enabled);
    await ref.read(profileDaoProvider).setRadialSoundEnabled(enabled);
  }

  Future<void> setNavStyle(OxNavStyle style) async {
    state = state.copyWith(navStyle: style);
    await ref.read(profileDaoProvider).setNavStyle(style);
  }

  Future<void> setAllSongsShuffle(bool enabled) async {
    state = state.copyWith(allSongsShuffle: enabled);
    await ref.read(profileDaoProvider).setAllSongsShuffle(enabled);
  }
}

final profileProvider = NotifierProvider<ProfileNotifier, AppProfile>(
  ProfileNotifier.new,
);

// ---------------------------------------------------------------------------
// Library & Persistence Streams
// ---------------------------------------------------------------------------

final allSongsProvider = StreamProvider<List<Song>>((ref) {
  return ref.watch(songDaoProvider).watchAllSongs();
});

final sortedSongsProvider = Provider<List<Song>>((ref) {
  final songs = ref.watch(allSongsProvider).value ?? const <Song>[];
  final sort = ref.watch(songSortProvider);
  final query = ref.watch(songSearchQueryProvider).trim().toLowerCase();

  var filtered = query.isEmpty
      ? List<Song>.from(songs)
      : songs
          .where(
            (s) =>
                s.title.toLowerCase().contains(query) ||
                s.artist.toLowerCase().contains(query),
          )
          .toList();

  switch (sort) {
    case SongSortOption.titleAsc:
      filtered.sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      );
    case SongSortOption.recentlyAdded:
      filtered.sort((a, b) => b.addedAt.compareTo(a.addedAt));
    case SongSortOption.duration:
      filtered.sort((a, b) => b.duration.compareTo(a.duration));
  }
  return filtered;
});

final frequentlyPlayedProvider = StreamProvider<List<Song>>((ref) {
  return ref.watch(songDaoProvider).watchFrequentlyPlayed(limit: 15);
});

final playlistsProvider = StreamProvider<List<Playlist>>((ref) {
  return ref.watch(playlistDaoProvider).watchAllPlaylists();
});

final downloadTasksProvider = StreamProvider<List<DownloadTask>>((ref) {
  return ref.watch(downloadDaoProvider).watchAllTasks();
});

// ---------------------------------------------------------------------------
// Services & Playback State
// ---------------------------------------------------------------------------

final audioQueryServiceProvider = Provider<AudioQueryService>((ref) {
  return AudioQueryService();
});

class DeviceSongsNotifier extends Notifier<AsyncValue<List<DeviceAudioSong>>> {
  @override
  AsyncValue<List<DeviceAudioSong>> build() {
    unawaited(_load());
    return const AsyncValue.loading();
  }

  Future<void> _load() async {
    state = const AsyncValue.loading();
    try {
      final service = ref.read(audioQueryServiceProvider);
      final list = await service.scanDeviceSongs();
      state = AsyncValue.data(list);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  Future<void> refresh({bool requestPermission = false}) async {
    state = const AsyncValue.loading();
    try {
      final service = ref.read(audioQueryServiceProvider);
      if (requestPermission) {
        await service.requestPermission();
      }
      final list = await service.scanDeviceSongs();
      state = AsyncValue.data(list);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }
}

final deviceSongsProvider =
    NotifierProvider<DeviceSongsNotifier, AsyncValue<List<DeviceAudioSong>>>(
  DeviceSongsNotifier.new,
);

final linkResolverProvider = Provider<LinkResolver>((ref) {
  return LinkResolver();
});

final youtubeExtractorProvider = Provider<YouTubeExtractor>((ref) {
  return YouTubeExtractor();
});

final downloadServiceProvider = Provider<DownloadService>((ref) {
  final service = DownloadService(
    downloadDao: ref.watch(downloadDaoProvider),
    songDao: ref.watch(songDaoProvider),
    playlistDao: ref.watch(playlistDaoProvider),
    linkResolver: ref.watch(linkResolverProvider),
    youtubeExtractor: ref.watch(youtubeExtractorProvider),
  );
  unawaited(service.recoverInterruptedTasks());
  return service;
});

final playerServiceProvider = Provider<PlayerService>((ref) {
  final service = PlayerService(
    songDao: ref.watch(songDaoProvider),
    profileDao: ref.watch(profileDaoProvider),
  );
  unawaited(service.init());
  ref.onDispose(service.dispose);
  return service;
});

class PlaybackNotifier extends Notifier<OxPlaybackSnapshot> {
  @override
  OxPlaybackSnapshot build() {
    final service = ref.watch(playerServiceProvider);
    void listener() {
      state = service.snapshot;
    }

    service.addListener(listener);
    ref.onDispose(() {
      service.removeListener(listener);
    });
    return service.snapshot;
  }
}

final playbackProvider =
    NotifierProvider<PlaybackNotifier, OxPlaybackSnapshot>(
  PlaybackNotifier.new,
);
