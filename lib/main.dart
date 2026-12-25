import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/constants/ox_constants.dart';
import 'core/providers/providers.dart';
import 'core/theme/ox_theme.dart';
import 'data/models/app_profile.dart';
import 'pages/all_mp3/all_mp3_page.dart';
import 'pages/all_songs/all_songs_page.dart';
import 'pages/download/download_page.dart';
import 'pages/home/home_page.dart';
import 'pages/play/play_page.dart';
import 'pages/playlists/playlists_page.dart';
import 'pages/settings/settings_page.dart';
import 'widgets/mini_player.dart';
import 'widgets/ox_bottom_nav_bar.dart';
import 'widgets/radial_nav_overlay.dart';
import 'widgets/splash/ox_splash.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const ProviderScope(
      child: OxApp(),
    ),
  );
}

class OxApp extends StatelessWidget {
  const OxApp({
    super.key,
    this.showSplash = true,
  });

  /// Cold-start splash flag (set to false in widget tests that skip splash wait).
  final bool showSplash;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ox',
      debugShowCheckedModeBanner: false,
      theme: OxTheme.dark(),
      home: OxRootShell(showSplash: showSplash),
    );
  }
}

class OxRootShell extends ConsumerStatefulWidget {
  const OxRootShell({
    super.key,
    this.showSplash = true,
  });

  final bool showSplash;

  @override
  ConsumerState<OxRootShell> createState() => _OxRootShellState();
}

class _OxRootShellState extends ConsumerState<OxRootShell>
    with WidgetsBindingObserver {
  late bool _splashVisible;
  bool _playRouteOpen = false;

  @override
  void initState() {
    super.initState();
    _splashVisible = widget.showSplash;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Warm resume never replays the cold-start splash.
    if (state == AppLifecycleState.resumed && _splashVisible) {
      // Splash only finishes once on initial cold start; warm resume skips it.
    }
  }

  Future<void> _openPlayPage() async {
    if (_playRouteOpen || !mounted) return;
    setState(() => _playRouteOpen = true);
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        transitionDuration: const Duration(milliseconds: 300),
        reverseTransitionDuration: const Duration(milliseconds: 240),
        pageBuilder: (_, _, _) => const PlayPage(),
        transitionsBuilder: (_, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          );
          return SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 1),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          );
        },
      ),
    );
    if (mounted) {
      setState(() => _playRouteOpen = false);
    } else {
      _playRouteOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final pageIndex = ref.watch(pageIndexProvider);
    final navStyle = ref.watch(profileProvider.select((p) => p.navStyle));
    final allSongsMultiSelectActive =
        ref.watch(allSongsMultiSelectActiveProvider);
    final hideMiniForSelection =
        pageIndex == OxConstants.pageAllSongs && allSongsMultiSelectActive;
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 40;
    // Keep PlayerService alive from root build.
    ref.watch(playerServiceProvider);

    return PopScope(
      canPop: pageIndex == 0 && !_playRouteOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && pageIndex != 0 && !_playRouteOpen) {
          ref.read(pageIndexProvider.notifier).setPage(0);
        }
      },
      child: Scaffold(
        backgroundColor: OxColors.background,
        body: Stack(
          children: [
            IndexedStack(
              index: pageIndex,
              children: [
                HomePage(onOpenPlay: _openPlayPage),
                AllSongsPage(onOpenPlay: _openPlayPage),
                PlaylistsPage(onOpenPlay: _openPlayPage),
                const DownloadPage(),
                AllMp3Page(onOpenPlay: _openPlayPage),
                const SettingsPage(),
              ],
            ),
            if (!_playRouteOpen && !hideMiniForSelection)
              MiniPlayer(onOpenPlay: _openPlayPage),
            if (navStyle == OxNavStyle.normal && !keyboardVisible)
              const Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: OxBottomNavBar(),
              )
            else if (navStyle == OxNavStyle.radial)
              const RadialNavOverlay(),
            Positioned.fill(
              child: IgnorePointer(
                ignoring: !_splashVisible,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 420),
                  switchOutCurve: Curves.easeOutCubic,
                  child: _splashVisible
                      ? OxSplash(
                          key: const ValueKey('ox_cold_splash'),
                          onCompleted: () {
                            if (mounted) {
                              setState(() => _splashVisible = false);
                            }
                          },
                        )
                      : const SizedBox.shrink(key: ValueKey('ox_splash_done')),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
