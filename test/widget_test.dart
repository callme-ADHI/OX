import 'dart:math' as math;

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ox/core/constants/ox_constants.dart';
import 'package:ox/core/providers/providers.dart';
import 'package:ox/core/theme/ox_theme.dart';
import 'package:ox/data/db/ox_database.dart';
import 'package:ox/data/models/app_profile.dart';
import 'package:ox/data/models/resolved_link.dart';
import 'package:ox/data/models/song.dart';
import 'package:ox/data/services/audio_query_service.dart';
import 'package:ox/data/services/link_resolver.dart';
import 'package:ox/data/services/player_service.dart';
import 'package:ox/main.dart';
import 'package:ox/pages/download/download_page.dart';
import 'package:ox/pages/play/play_page.dart';
import 'package:ox/pages/playlists/playlist_detail_page.dart';
import 'package:ox/widgets/mini_player.dart';
import 'package:ox/widgets/ox_bottom_nav_bar.dart';
import 'package:ox/widgets/radial_nav_overlay.dart';
import 'package:ox/widgets/song_tile.dart';
import 'package:ox/widgets/splash/ox_splash.dart';
import 'package:ox/widgets/vinyl_disk.dart';

class _FakeLinkResolver extends LinkResolver {
  @override
  Future<ResolvedLink> resolve(String rawInput) async {
    return const ResolvedLink(
      type: ResolvedLinkType.single,
      source: LinkSource.direct,
      originalUrl: 'https://example.com/song.mp3',
      items: [
        ResolvedTrackMeta(
          id: 'resolved-1',
          sourceUrl: 'https://example.com/song.mp3',
          streamUrl: 'https://example.com/song.mp3',
          title: 'Solar Echo',
          artist: 'Ox Trio',
          source: LinkSource.direct,
          duration: Duration(seconds: 210),
        ),
      ],
    );
  }
}

class _FakeAudioQueryService extends AudioQueryService {
  _FakeAudioQueryService(this.items);
  final List<DeviceAudioSong> items;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<List<DeviceAudioSong>> scanDeviceSongs() async => items;

  @override
  Future<Song> importDeviceSong(DeviceAudioSong item, songDao) async {
    return songDao.upsertSong(item.song.copyWith(id: 'imported_${item.deviceId}'));
  }
}

Future<void> _disposeTestTree(
  WidgetTester tester,
  ProviderContainer container,
  OxDatabase db, {
  PlayerService? playerService,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  container.dispose();
  playerService?.dispose();
  // Flush Drift StreamQueryStore cancellation timers inside FakeAsync before closing DB.
  await tester.pump(const Duration(milliseconds: 50));
  await db.close();
}

void main() {
  testWidgets('OxSplash animates and completes once at 2000ms', (tester) async {
    var completed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OxSplash(onCompleted: () => completed = true),
        ),
      ),
    );

    expect(find.bySemanticsLabel('Ox'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    expect(completed, isFalse);

    await tester.pump(const Duration(milliseconds: 1600));
    expect(completed, isTrue);
  });

  testWidgets('RadialNavOverlay activates on bottom hold and selects by angle',
      (tester) async {
    final db = OxDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                Positioned.fill(child: SizedBox()),
                RadialNavOverlay(),
              ],
            ),
          ),
        ),
      ),
    );

    final size = tester.getSize(find.byType(Scaffold));
    final startPos = Offset(size.width / 2, size.height - 30);

    // Hold inside bottom 80px zone for >150ms.
    final gesture = await tester.startGesture(startPos);
    await tester.pump(const Duration(milliseconds: 200));

    // Arc items should now be visible (6 slots).
    expect(find.byIcon(Icons.home_outlined), findsOneWidget);
    expect(find.byIcon(Icons.tune_rounded), findsOneWidget);

    // Drag up-right toward SETTINGS (slot 5, near right end of arc).
    await gesture.moveTo(Offset(size.width / 2 + 130, size.height - 130));
    await tester.pump();
    expect(find.text('SETTINGS'), findsOneWidget);

    // Release -> updates pageIndexProvider to 5 (Settings).
    await gesture.up();
    await tester.pumpAndSettle();

    expect(container.read(pageIndexProvider), OxConstants.pageSettings);

    await _disposeTestTree(tester, container, db);
  });

  testWidgets('OxApp Home, All Songs search, PlayPage, MiniPlayer, and Playlists',
      (tester) async {
    final db = OxDatabase.forTesting(NativeDatabase.memory());
    final playerService = PlayerService(
      songDao: db.songDao,
      profileDao: db.profileDao,
      enablePlatformPlugins: false,
    );

    final sampleSongs = [
      Song(
        id: 's1',
        filePath: '/tmp/nocturne.mp3',
        title: 'Nocturne',
        artist: 'Luna',
        duration: const Duration(seconds: 195),
        addedAt: DateTime(2026, 2, 1),
        playCount: 3,
      ),
      Song(
        id: 's2',
        filePath: '/tmp/aurora.mp3',
        title: 'Aurora',
        artist: 'Sol',
        duration: const Duration(seconds: 145),
        addedAt: DateTime(2026, 2, 2),
        playCount: 1,
      ),
    ];
    for (final s in sampleSongs) {
      await db.songDao.upsertSong(s);
    }

    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        playerServiceProvider.overrideWithValue(playerService),
        audioQueryServiceProvider.overrideWithValue(
          _FakeAudioQueryService(const []),
        ),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const OxApp(showSplash: false),
      ),
    );
    await tester.pumpAndSettle();

    // Home shows placeholder & Frequently Played horizontal list.
    expect(find.text('Nothing played yet'), findsOneWidget);
    expect(find.text('Frequently Played'), findsOneWidget);
    expect(find.text('Nocturne'), findsOneWidget);

    // Switch to All Songs (index 1).
    container.read(pageIndexProvider.notifier).setPage(OxConstants.pageAllSongs);
    await tester.pumpAndSettle();

    expect(find.text('All Songs'), findsOneWidget);
    expect(find.text('Aurora'), findsOneWidget);
    expect(find.text('Nocturne'), findsOneWidget);

    // Expandable search filters live.
    await tester.tap(find.byKey(const ValueKey('all_songs_search_toggle')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('all_songs_search_field')),
      'Aurora',
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(SongTile),
        matching: find.text('Aurora'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(SongTile),
        matching: find.text('Nocturne'),
      ),
      findsNothing,
    );

    // Clear search and tap Aurora -> opens gesture-only PlayPage with VinylDisk.
    await tester.tap(find.byKey(const ValueKey('all_songs_search_toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aurora').first);
    await tester.pumpAndSettle();

    final playFinder = find.byType(PlayPage);
    expect(playFinder, findsOneWidget);
    expect(find.byType(VinylDisk), findsOneWidget);
    // PlayPage itself must have zero playback control buttons or scrubber slider.
    expect(
      find.descendant(of: playFinder, matching: find.byType(Slider)),
      findsNothing,
    );
    expect(
      find.descendant(of: playFinder, matching: find.byIcon(Icons.shuffle_rounded)),
      findsNothing,
    );
    expect(
      find.descendant(of: playFinder, matching: find.byIcon(Icons.skip_previous_rounded)),
      findsNothing,
    );
    expect(
      find.descendant(of: playFinder, matching: find.byIcon(Icons.skip_next_rounded)),
      findsNothing,
    );
    expect(
      find.descendant(of: playFinder, matching: find.byIcon(Icons.repeat_rounded)),
      findsNothing,
    );
    expect(
      find.descendant(of: playFinder, matching: find.byIcon(Icons.queue_music_rounded)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: playFinder, matching: find.byIcon(Icons.playlist_add_rounded)),
      findsOneWidget,
    );

    // Tap disk toggles playback.
    final wasPlaying = container.read(playerServiceProvider).isPlaying;
    await tester.tap(find.byType(VinylDisk));
    await tester.pump(const Duration(milliseconds: 50));
    expect(container.read(playerServiceProvider).isPlaying, !wasPlaying);

    // Dismiss PlayPage via chevron down -> MiniPlayer appears.
    await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
    await tester.pumpAndSettle();

    expect(find.byType(PlayPage), findsNothing);
    expect(find.byType(MiniPlayer), findsOneWidget);

    // Switch to Playlists (index 2) and create a playlist.
    container.read(pageIndexProvider.notifier).setPage(OxConstants.pagePlaylists);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('new_playlist_row')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('playlist_name_input')),
      'Vinyl Club',
    );
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(find.text('Vinyl Club'), findsOneWidget);

    await _disposeTestTree(
      tester,
      container,
      db,
      playerService: playerService,
    );
  });

  testWidgets('OxApp All MP3, Download, and Settings flows', (tester) async {
    final db = OxDatabase.forTesting(NativeDatabase.memory());
    final playerService = PlayerService(
      songDao: db.songDao,
      profileDao: db.profileDao,
      enablePlatformPlugins: false,
    );
    final deviceItems = [
      DeviceAudioSong(
        deviceId: 77,
        song: Song(
          id: 'dev_77',
          filePath: '/storage/music/velvet.mp3',
          title: 'Velvet Groove',
          artist: 'Device Artist',
          duration: const Duration(seconds: 180),
          deviceAudioId: 77,
          addedAt: DateTime(2026, 2, 3),
        ),
      ),
    ];
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        playerServiceProvider.overrideWithValue(playerService),
        linkResolverProvider.overrideWithValue(_FakeLinkResolver()),
        audioQueryServiceProvider.overrideWithValue(
          _FakeAudioQueryService(deviceItems),
        ),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const OxApp(showSplash: false),
      ),
    );
    await tester.pumpAndSettle();

    // Switch to Download (index 3) and resolve link preview.
    container.read(pageIndexProvider.notifier).setPage(OxConstants.pageDownload);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('download_url_input')),
      'https://example.com/song.mp3',
    );
    await tester.tap(find.byKey(const ValueKey('download_resolve_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Solar Echo'), findsOneWidget);

    // Switch to Settings (index 5) and toggle haptics + navigation bar style.
    container.read(pageIndexProvider.notifier).setPage(OxConstants.pageSettings);
    await tester.pumpAndSettle();
    // Normal nav bar is active by default.
    expect(find.byType(OxBottomNavBar), findsOneWidget);
    expect(find.byType(RadialNavOverlay), findsNothing);
    expect(container.read(profileProvider).navStyle, OxNavStyle.normal);

    await tester.tap(find.byKey(const ValueKey('settings_nav_radial')));
    await tester.pumpAndSettle();
    expect(container.read(profileProvider).navStyle, OxNavStyle.radial);
    expect(find.byType(RadialNavOverlay), findsOneWidget);
    expect(find.byType(OxBottomNavBar), findsNothing);

    await tester.tap(find.byKey(const ValueKey('settings_nav_normal')));
    await tester.pumpAndSettle();
    expect(container.read(profileProvider).navStyle, OxNavStyle.normal);

    expect(find.text('Radial Haptics'), findsOneWidget);
    expect(container.read(profileProvider).hapticsEnabled, isTrue);
    await tester.tap(find.text('Radial Haptics'));
    await tester.pumpAndSettle();
    expect(container.read(profileProvider).hapticsEnabled, isFalse);

    // Switch to All MP3 (index 4) and add device song to library.
    container.read(pageIndexProvider.notifier).setPage(OxConstants.pageAllMp3);
    await tester.pumpAndSettle();
    expect(find.text('Velvet Groove'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('all_mp3_add_77')));
    await tester.pumpAndSettle();
    final librarySongs = container.read(allSongsProvider).value ?? const <Song>[];
    expect(librarySongs.any((s) => s.title == 'Velvet Groove'), isTrue);

    await _disposeTestTree(
      tester,
      container,
      db,
      playerService: playerService,
    );
  });

  testWidgets('DownloadPage standalone resolves link preview', (tester) async {
    final db = OxDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        linkResolverProvider.overrideWithValue(_FakeLinkResolver()),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: DownloadPage()),
        ),
      ),
    );
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('download_url_input')),
      'https://example.com/song.mp3',
    );
    await tester.tap(find.byKey(const ValueKey('download_resolve_btn')));
    await tester.pump();
    await tester.pump();
    expect(find.text('Solar Echo'), findsOneWidget);

    await _disposeTestTree(tester, container, db);
  });

  testWidgets(
      'VinylDisk spins at 30s/rev with 6° tick haptics, fixes 9 o\'clock wraparound seek, and disambiguates tap vs swipe vs rotate',
      (tester) async {
    final haptics = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        haptics.add(call.arguments?.toString() ?? 'default');
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final emittedDeltas = <Duration>[];
    var toggleCount = 0;
    var skipNextCount = 0;
    var skipPrevCount = 0;
    var isPlaying = true;
    var songId = 'song-a';
    var hapticsEnabled = true;
    late StateSetter rebuildHost;

    Widget buildDisk() {
      return MaterialApp(
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) {
                rebuildHost = setState;
                return VinylDisk(
                  songId: songId,
                  isPlaying: isPlaying,
                  currentPosition: const Duration(seconds: 10),
                  hapticsEnabled: hapticsEnabled,
                  size: 260,
                  onSeekRelative: emittedDeltas.add,
                  onTogglePlay: () => toggleCount++,
                  onSkipNext: () => skipNextCount++,
                  onSkipPrevious: () => skipPrevCount++,
                );
              },
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(buildDisk());
    await tester.pump(const Duration(seconds: 15));

    Transform getRotateTransform() {
      return tester.widget<Transform>(
        find.byWidgetPredicate(
          (w) =>
              w is Transform &&
              w.transform.storage[0] != 1.0 &&
              w.child is SizedBox,
        ),
      );
    }

    final angleAt15s = math.atan2(
      getRotateTransform().transform.storage[1],
      getRotateTransform().transform.storage[0],
    );
    // After 15s at 12°/s (30s/rev), rotation is ~pi radians (180°).
    expect(angleAt15s.abs(), closeTo(math.pi, 0.15));
    // 180° rotated / 6° per tick => ~30 selectionClick ticks.
    final spinTicks =
        haptics.where((h) => h == 'HapticFeedbackType.selectionClick').length;
    expect(spinTicks, inInclusiveRange(28, 32));

    // Flip isPlaying -> false: coasts smoothly forward via 400ms deceleration.
    rebuildHost(() => isPlaying = false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    // Tap disk -> emits onTogglePlay + single mediumImpact haptic.
    haptics.clear();
    await tester.tap(find.byType(VinylDisk));
    await tester.pump(const Duration(milliseconds: 20));
    expect(toggleCount, 1);
    expect(
      haptics.where((h) => h == 'HapticFeedbackType.mediumImpact').length,
      1,
    );

    // Fast horizontal swipe left -> triggers onSkipNext + double mediumImpact (no seek!).
    haptics.clear();
    emittedDeltas.clear();
    await tester.fling(find.byType(VinylDisk), const Offset(-240, 0), 1000);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 350));
    expect(skipNextCount, 1);
    expect(skipPrevCount, 0);
    expect(emittedDeltas, isEmpty);
    expect(
      haptics.where((h) => h == 'HapticFeedbackType.mediumImpact').length,
      2,
    );

    // Fast horizontal swipe right -> triggers onSkipPrevious + double mediumImpact.
    haptics.clear();
    await tester.fling(find.byType(VinylDisk), const Offset(240, 0), 1000);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 350));
    expect(skipPrevCount, 1);
    expect(emittedDeltas, isEmpty);
    expect(
      haptics.where((h) => h == 'HapticFeedbackType.mediumImpact').length,
      2,
    );

    // Swap songId via parent rebuild runs cleanly without error.
    rebuildHost(() => songId = 'song-b');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    // Drag clockwise across the 9 o'clock (-180° / +180°) boundary seam:
    // (-80, +12) -> atan2 = +171.5°, (-80, -12) -> atan2 = -171.5°.
    // Normalized clockwise delta = +17.0° -> +1417ms (MUST NOT jump -28.5s).
    final center = tester.getCenter(find.byType(VinylDisk));
    haptics.clear();
    emittedDeltas.clear();
    final seamCw = await tester.startGesture(center + const Offset(-80, 12));
    await seamCw.moveBy(const Offset(0, -24));
    await tester.pump();
    await seamCw.up();
    await tester.pump();

    final seamCwMs =
        emittedDeltas.fold<int>(0, (sum, d) => sum + d.inMilliseconds);
    expect(seamCwMs, inInclusiveRange(1000, 1900));
    expect(skipNextCount, 1);
    expect(skipPrevCount, 1);

    // Reverse counter-clockwise across the 9 o'clock seam -> negative rewind.
    emittedDeltas.clear();
    final seamCcw = await tester.startGesture(center + const Offset(-80, -12));
    await seamCcw.moveBy(const Offset(0, 24));
    await tester.pump();
    await seamCcw.up();
    await tester.pump();

    final seamCcwMs =
        emittedDeltas.fold<int>(0, (sum, d) => sum + d.inMilliseconds);
    expect(seamCcwMs, inInclusiveRange(-1900, -1000));

    // 90° clockwise from 12 o'clock to 3 o'clock = +7500ms and 15 ticks (90°/6°).
    haptics.clear();
    emittedDeltas.clear();
    final qtr = await tester.startGesture(center + const Offset(0, -80));
    await qtr.moveTo(center + const Offset(80, 0));
    await tester.pump();
    await qtr.up();
    await tester.pump();

    final qtrMs =
        emittedDeltas.fold<int>(0, (sum, d) => sum + d.inMilliseconds);
    expect(qtrMs, inInclusiveRange(6500, 8500));
    expect(
      haptics.where((h) => h == 'HapticFeedbackType.selectionClick').length,
      inInclusiveRange(14, 16),
    );

    // Slow horizontal drag (< 300 px/s) along 12 o'clock rim rotates & seeks without skipping.
    emittedDeltas.clear();
    final slowRim = await tester.startGesture(center + const Offset(-30, -80));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await slowRim.moveBy(const Offset(10, 0));
    }
    await slowRim.up();
    await tester.pump();
    final slowRimMs =
        emittedDeltas.fold<int>(0, (sum, d) => sum + d.inMilliseconds);
    expect(slowRimMs, greaterThan(2000));
    expect(skipNextCount, 1);
    expect(skipPrevCount, 1);

    // Verify hapticsEnabled = false suppresses all tick/tap/skip haptics.
    rebuildHost(() {
      hapticsEnabled = false;
      isPlaying = true;
    });
    haptics.clear();
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.byType(VinylDisk));
    await tester.pump(const Duration(milliseconds: 20));
    await tester.fling(find.byType(VinylDisk), const Offset(-240, 0), 1000);
    await tester.pump(const Duration(milliseconds: 450));
    expect(haptics, isEmpty);
  });

  testWidgets(
      'All Songs multi-select, batch add/delete, non-destructive swipe-to-queue, visible Queue reorder, and Fullscreen Pure-Disk Play',
      (tester) async {
    final db = OxDatabase.forTesting(NativeDatabase.memory());
    final playerService = PlayerService(
      songDao: db.songDao,
      profileDao: db.profileDao,
      enablePlatformPlugins: false,
    );

    final tracks = [
      Song(
        id: 't1',
        filePath: '/tmp/amber.mp3',
        title: 'Amber Glow',
        artist: 'Artist 1',
        duration: const Duration(seconds: 180),
        addedAt: DateTime(2026, 2, 1),
      ),
      Song(
        id: 't2',
        filePath: '/tmp/breeze.mp3',
        title: 'Breeze',
        artist: 'Artist 2',
        duration: const Duration(seconds: 210),
        addedAt: DateTime(2026, 2, 2),
      ),
      Song(
        id: 't3',
        filePath: '/tmp/cascade.mp3',
        title: 'Cascade',
        artist: 'Artist 3',
        duration: const Duration(seconds: 195),
        addedAt: DateTime(2026, 2, 3),
      ),
    ];
    for (final s in tracks) {
      await db.songDao.upsertSong(s);
    }
    final playlist = await db.playlistDao.createPlaylist(
      'Roadtrip',
      initialSongIds: ['t1'],
    );

    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        playerServiceProvider.overrideWithValue(playerService),
        audioQueryServiceProvider.overrideWithValue(
          _FakeAudioQueryService(const []),
        ),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const OxApp(showSplash: false),
      ),
    );
    await tester.pumpAndSettle();

    // Go to All Songs.
    container.read(pageIndexProvider.notifier).setPage(OxConstants.pageAllSongs);
    await tester.pumpAndSettle();
    final allShuffleBtnFinder =
        find.byKey(const ValueKey('all_songs_shuffle_btn'));
    expect(allShuffleBtnFinder, findsOneWidget);

    // Shuffle starts OFF (neutral surface) -> tap turns it ON (red) -> tap again restores normal order.
    expect(playerService.shuffleEnabled, isFalse);
    await tester.tap(allShuffleBtnFinder);
    await tester.pumpAndSettle();
    expect(playerService.shuffleEnabled, isTrue);
    final shuffleOnStyle = tester
        .widget<ButtonStyleButton>(allShuffleBtnFinder)
        .style;
    expect(shuffleOnStyle?.backgroundColor?.resolve({}), OxColors.accent);

    await tester.tap(allShuffleBtnFinder);
    await tester.pumpAndSettle();
    expect(playerService.shuffleEnabled, isFalse);
    expect(playerService.queue.map((s) => s.id), ['t1', 't2', 't3']);
    final shuffleOffStyle = tester
        .widget<ButtonStyleButton>(allShuffleBtnFinder)
        .style;
    expect(shuffleOffStyle?.backgroundColor?.resolve({}), OxColors.surface);
    await playerService.stop();
    while (playerService.queue.isNotEmpty) {
      await playerService.removeQueueEntryAt(0);
    }
    await tester.pumpAndSettle();

    // Swipe right on Breeze to Play Next (queues it as track 0 since idle).
    await tester.fling(
      find.byKey(const ValueKey('all_swipe_t2')),
      const Offset(420, 0),
      1200,
    );
    await tester.pumpAndSettle();
    expect(playerService.queue.map((s) => s.id), ['t2']);

    // Queued notification auto-dismisses within 5s (timer closes it at 4s).
    await tester.pump(const Duration(seconds: 4, milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.textContaining('Playing next:'), findsNothing);

    // Swipe left on Cascade to Add to Queue -> appends after Breeze!
    await tester.fling(
      find.byKey(const ValueKey('all_swipe_t3')),
      const Offset(-420, 0),
      1200,
    );
    await tester.pumpAndSettle();
    expect(playerService.queue.map((s) => s.id), ['t2', 't3']);

    // Enter multi-select in All Songs, select Amber Glow + Cascade, batch-add to Roadtrip.
    await tester.tap(find.byKey(const ValueKey('all_songs_select_toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Amber Glow'));
    await tester.tap(find.text('Cascade'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('all_songs_bulk_add_playlist')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Roadtrip'));
    await tester.pumpAndSettle();

    final updatedPl = await db.playlistDao.watchPlaylist(playlist.id).first;
    expect(updatedPl!.songIds, ['t1', 't3']);

    // Multi-select Breeze and batch-delete it cleanly from All Songs.
    await tester.tap(find.byKey(const ValueKey('all_songs_select_toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Breeze').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('all_songs_bulk_delete')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Delete'),
      ),
    );
    await tester.pumpAndSettle();
    expect(await db.songDao.getSongById('t2'), isNull);

    // Go to Playlists -> open Roadtrip -> verify non-destructive swipe (does NOT remove song!).
    container.read(pageIndexProvider.notifier).setPage(OxConstants.pagePlaylists);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Roadtrip'));
    await tester.pumpAndSettle();
    expect(find.byType(PlaylistDetailPage), findsOneWidget);

    await tester.fling(
      find.byKey(ValueKey('pl_swipe_${playlist.id}_t1')),
      const Offset(-420, 0),
      1200,
    );
    await tester.pumpAndSettle();
    final stillInPl = await db.playlistDao.watchPlaylist(playlist.id).first;
    expect(stillInPl!.songIds, ['t1', 't3']); // Swipe did NOT delete from playlist!

    // MiniPlayer is visible inside PlaylistDetailPage when a song is loaded/playing!
    expect(
      find.descendant(
        of: find.byType(PlaylistDetailPage),
        matching: find.byType(MiniPlayer),
      ),
      findsOneWidget,
    );

    // Tapping Shuffle inside playlist persists playlist-level shuffle ON & keeps it ON
    // when tapping another song inside the playlist.
    await tester.tap(find.byKey(const ValueKey('playlist_shuffle_btn')));
    await tester.pumpAndSettle();
    final plShuffled = await db.playlistDao.watchPlaylist(playlist.id).first;
    expect(plShuffled!.shuffleEnabled, isTrue);
    expect(playerService.shuffleEnabled, isTrue);
    await tester.tap(find.text('Cascade').first);
    await tester.pumpAndSettle();
    expect(playerService.shuffleEnabled, isTrue);
    await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
    await tester.pumpAndSettle();

    // Tap Play All -> opens PlayPage -> toggle Fullscreen Pure-Disk mode!
    await tester.tap(find.byKey(const ValueKey('playlist_play_all_btn')));
    await tester.pumpAndSettle();
    final playPageFinder = find.byType(PlayPage);
    expect(playPageFinder, findsOneWidget);
    expect(find.byKey(const ValueKey('play_fullscreen_toggle')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('play_fullscreen_toggle')));
    await tester.pumpAndSettle();
    // In Fullscreen Pure-Disk mode, chrome (queue & playlist icons) are gone,
    // leaving only the rotating VinylDisk interactive in center!
    expect(
      find.descendant(of: playPageFinder, matching: find.byType(VinylDisk)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: playPageFinder,
        matching: find.byIcon(Icons.queue_music_rounded),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: playPageFinder,
        matching: find.byIcon(Icons.playlist_add_rounded),
      ),
      findsNothing,
    );

    // Tapping VinylDisk still toggles play/pause while fullscreen!
    final wasPlayingFs = playerService.isPlaying;
    await tester.tap(find.byType(VinylDisk));
    await tester.pump(const Duration(milliseconds: 50));
    expect(playerService.isPlaying, !wasPlayingFs);

    // Tapping the pitch-black margin outside disk flashes Exit Fullscreen pill cleanly.
    await tester.tapAt(const Offset(10, 10));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('play_fullscreen_exit')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('play_fullscreen_exit')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      find.descendant(
        of: playPageFinder,
        matching: find.byIcon(Icons.queue_music_rounded),
      ),
      findsOneWidget,
    );

    // Pause disk so pumpAndSettle can verify modal transitions cleanly too.
    await tester.tap(find.byType(VinylDisk));
    await tester.pump(const Duration(milliseconds: 500));

    // Dismiss any lingering SnackBar before tapping the bottom Queue button.
    ScaffoldMessenger.of(tester.element(playPageFinder)).clearSnackBars();
    await tester.pumpAndSettle();

    // Open visible Queue Sheet from PlayPage and verify songs are listed.
    await tester.tap(
      find.descendant(
        of: playPageFinder,
        matching: find.byIcon(Icons.queue_music_rounded),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Queue ('), findsOneWidget);

    // Pop Queue sheet, PlayPage, and PlaylistDetailPage cleanly before disposal.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
    await tester.pumpAndSettle();

    await _disposeTestTree(
      tester,
      container,
      db,
      playerService: playerService,
    );
  });
}
