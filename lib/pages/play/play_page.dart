import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers/providers.dart';
import '../../core/theme/ox_theme.dart';
import '../../data/models/song.dart';
import '../../widgets/playlist_picker_sheet.dart';
import '../../widgets/queue_sheet.dart';
import '../../widgets/vinyl_disk.dart';

class PlayPage extends ConsumerStatefulWidget {
  const PlayPage({super.key});

  @override
  ConsumerState<PlayPage> createState() => _PlayPageState();
}

class _PlayPageState extends ConsumerState<PlayPage>
    with TickerProviderStateMixin {
  double _dragOffsetY = 0.0;
  bool _isFullscreen = false;
  bool _fullscreenHudVisible = false;
  Timer? _hudTimer;

  late final AnimationController _fullscreenController;
  late final Animation<double> _fullscreenCurve;
  late final AnimationController _auraController;

  @override
  void initState() {
    super.initState();
    _fullscreenController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    _fullscreenCurve = CurvedAnimation(
      parent: _fullscreenController,
      curve: Curves.easeInOutCubicEmphasized,
    );

    _auraController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3800),
    );
    if (ref.read(playbackProvider).isPlaying) {
      _auraController.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _hudTimer?.cancel();
    if (_isFullscreen) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    _fullscreenController.dispose();
    _auraController.dispose();
    super.dispose();
  }

  void _enterFullscreen() {
    if (_isFullscreen) return;
    _hudTimer?.cancel();
    setState(() {
      _isFullscreen = true;
      _fullscreenHudVisible = false;
      _dragOffsetY = 0.0;
    });
    _fullscreenController.forward();
    unawaited(
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
    );
  }

  void _exitFullscreen() {
    if (!_isFullscreen) return;
    _hudTimer?.cancel();
    setState(() {
      _isFullscreen = false;
      _fullscreenHudVisible = false;
      _dragOffsetY = 0.0;
    });
    _fullscreenController.reverse();
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  }

  void _flashExitHud() {
    if (!_isFullscreen) return;
    _hudTimer?.cancel();
    setState(() => _fullscreenHudVisible = true);
    _hudTimer = Timer(const Duration(milliseconds: 2200), () {
      if (mounted && _isFullscreen) {
        setState(() => _fullscreenHudVisible = false);
      }
    });
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    final next = _dragOffsetY + details.delta.dy;
    setState(() {
      _dragOffsetY = next < 0 ? 0.0 : next;
    });
  }

  void _handleVerticalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (_isFullscreen) {
      if (_dragOffsetY > 90 || velocity > 480) {
        _exitFullscreen();
        return;
      }
      setState(() {
        _dragOffsetY = 0.0;
      });
      return;
    }

    if (_dragOffsetY > 110 || velocity > 550) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _dragOffsetY = 0.0;
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(
      playbackProvider.select((s) => s.isPlaying),
      (prev, next) {
        if (next && !_auraController.isAnimating) {
          _auraController.repeat(reverse: true);
        } else if (!next && _auraController.isAnimating) {
          _auraController.stop();
        }
      },
    );

    final playback = ref.watch(playbackProvider);
    final profile = ref.watch(profileProvider);
    final service = ref.read(playerServiceProvider);
    final song = playback.currentSong;

    final totalDuration = playback.duration > Duration.zero
        ? playback.duration
        : (song?.duration ?? Duration.zero);
    final effectiveProgress = playback.progress.clamp(0.0, 1.0);
    final displayPosition = playback.position;
    final remaining = totalDuration - displayPosition;
    final safeRemaining = remaining.isNegative ? Duration.zero : remaining;
    final dismissOpacity = (1.0 - (_dragOffsetY / 420.0)).clamp(0.35, 1.0);

    return PopScope(
      canPop: !_isFullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isFullscreen) {
          _exitFullscreen();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: _isFullscreen ? _flashExitHud : null,
          onVerticalDragUpdate: _handleVerticalDragUpdate,
          onVerticalDragEnd: _handleVerticalDragEnd,
          child: Transform.translate(
            offset: Offset(0, _dragOffsetY),
            child: Opacity(
              opacity: dismissOpacity,
              child: Container(
                color: OxColors.background,
                child: SafeArea(
                  top: !_isFullscreen,
                  bottom: !_isFullscreen,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final w = constraints.maxWidth;
                      final h = constraints.maxHeight;

                      const topChromeHeight = 64.0;
                      const bottomChromeHeight = 186.0;
                      final middleBandHeight =
                          math.max(170.0, h - topChromeHeight - bottomChromeHeight);

                      final normalDiskSize = math
                          .min(
                            math.min(w * 0.74, middleBandHeight * 0.88),
                            300.0,
                          )
                          .clamp(150.0, 300.0);
                      final fullscreenDiskSize =
                          math.min(w * 0.94, h * 0.88).clamp(200.0, 560.0);
                      final normalCenterY =
                          topChromeHeight + middleBandHeight * 0.5;

                      return AnimatedBuilder(
                        animation: _fullscreenCurve,
                        builder: (context, _) {
                          final t = _fullscreenCurve.value;
                          final chromeOpacity = (1.0 - t * 2.2).clamp(0.0, 1.0);
                          final showChrome = chromeOpacity > 0.01;

                          final diskSize = lerpDouble(
                                normalDiskSize,
                                fullscreenDiskSize,
                                t,
                              ) ??
                              normalDiskSize;
                          final diskCenterY =
                              lerpDouble(normalCenterY, h * 0.5, t) ??
                                  normalCenterY;
                          final diskTop = diskCenterY - diskSize * 0.5;
                          final diskLeft = (w - diskSize) * 0.5;

                          final auraSize = diskSize * (1.28 + 0.14 * t);

                          return Stack(
                            clipBehavior: Clip.none,
                            children: [
                              // Ambient turntable radial aura breathing behind platter.
                              Positioned(
                                left: (w - auraSize) * 0.5,
                                top: diskCenterY - auraSize * 0.5,
                                child: IgnorePointer(
                                  child: AnimatedBuilder(
                                    animation: _auraController,
                                    builder: (context, _) {
                                      final pulse = playback.isPlaying
                                          ? (0.5 +
                                              0.5 *
                                                  Curves.easeInOutSine
                                                      .transform(
                                                    _auraController.value,
                                                  ))
                                          : 0.15;
                                      final alpha =
                                          (0.07 + 0.09 * pulse) * (1.0 + 0.55 * t);
                                      return Container(
                                        width: auraSize,
                                        height: auraSize,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          gradient: RadialGradient(
                                            colors: [
                                              OxColors.accent
                                                  .withValues(alpha: alpha),
                                              OxColors.accent.withValues(
                                                alpha: alpha * 0.25,
                                              ),
                                              Colors.transparent,
                                            ],
                                            stops: const [0.22, 0.62, 1.0],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),

                              // Top header & collapse handle (smoothly glides out on fullscreen).
                              if (showChrome)
                                Positioned(
                                  left: 24,
                                  right: 24,
                                  top: 6 - 24 * t,
                                  child: IgnorePointer(
                                    ignoring: _isFullscreen,
                                    child: Opacity(
                                      opacity: chromeOpacity,
                                      child: _TopPlayBar(
                                        onCollapse: () =>
                                            Navigator.of(context).pop(),
                                        onFullscreen: _enterFullscreen,
                                      ),
                                    ),
                                  ),
                                ),

                              // Bottom metadata, progress line, and queue/playlist affordances.
                              if (showChrome)
                                Positioned(
                                  left: 24,
                                  right: 24,
                                  bottom: 8 - 32 * t,
                                  child: IgnorePointer(
                                    ignoring: _isFullscreen,
                                    child: Opacity(
                                      opacity: chromeOpacity,
                                      child: _BottomPlaySection(
                                        song: song,
                                        effectiveProgress: effectiveProgress,
                                        displayPosition: displayPosition,
                                        safeRemaining: safeRemaining,
                                        userQueuedCount:
                                            playback.userQueuedCount,
                                        onOpenQueue: () =>
                                            showQueueSheet(context, ref),
                                        onAddToPlaylist: song == null
                                            ? null
                                            : () => showAddToPlaylistSheet(
                                                  context,
                                                  ref,
                                                  song,
                                                ),
                                      ),
                                    ),
                                  ),
                                ),

                              // Main rotating Vinyl Disk stage (always active & interactive).
                              Positioned(
                                left: diskLeft,
                                top: diskTop,
                                child: song != null
                                    ? VinylDisk(
                                        songId: song.id,
                                        albumArtUrl: song.artworkPath,
                                        isPlaying: playback.isPlaying,
                                        currentPosition: displayPosition,
                                        duration: totalDuration,
                                        hapticsEnabled: profile.hapticsEnabled,
                                        size: diskSize,
                                        onSeekRelative: (delta) =>
                                            service.seekRelative(
                                          delta.inMicroseconds / 1000000.0,
                                        ),
                                        onTogglePlay: service.togglePlayPause,
                                        onSkipNext: () => service.next(),
                                        onSkipPrevious: service.previous,
                                      )
                                    : SizedBox(
                                        width: diskSize,
                                        height: diskSize,
                                        child: const Center(
                                          child: Text(
                                            'No track loaded',
                                            style: TextStyle(
                                              color: OxColors.textSecondary,
                                            ),
                                          ),
                                        ),
                                      ),
                              ),

                              // Ephemeral exit button shown only briefly when tapping background
                              // in fullscreen mode; zero persistent UI on the pure-disk canvas.
                              if (_isFullscreen && _fullscreenHudVisible)
                                Positioned(
                                  top: MediaQuery.paddingOf(context).top + 12,
                                  right: 16,
                                  child: AnimatedOpacity(
                                    opacity: _fullscreenHudVisible ? 1.0 : 0.0,
                                    duration: const Duration(milliseconds: 220),
                                    child: Material(
                                      color: OxColors.surfaceElevated
                                          .withValues(alpha: 0.85),
                                      borderRadius: BorderRadius.circular(24),
                                      child: InkWell(
                                        key: const ValueKey(
                                          'play_fullscreen_exit',
                                        ),
                                        borderRadius: BorderRadius.circular(24),
                                        onTap: _exitFullscreen,
                                        child: const Padding(
                                          padding: EdgeInsets.symmetric(
                                            horizontal: 14,
                                            vertical: 8,
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.fullscreen_exit_rounded,
                                                color: OxColors.textPrimary,
                                                size: 18,
                                              ),
                                              SizedBox(width: 6),
                                              Text(
                                                'Exit Fullscreen',
                                                style: TextStyle(
                                                  color: OxColors.textPrimary,
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w500,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopPlayBar extends StatelessWidget {
  const _TopPlayBar({
    required this.onCollapse,
    required this.onFullscreen,
  });

  final VoidCallback onCollapse;
  final VoidCallback onFullscreen;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 38,
          height: 4,
          decoration: BoxDecoration(
            color: OxColors.border,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            IconButton(
              onPressed: onCollapse,
              icon: const Icon(
                Icons.keyboard_arrow_down_rounded,
                color: OxColors.textSecondary,
                size: 28,
              ),
            ),
            const Spacer(),
            const Text(
              'NOW PLAYING',
              style: TextStyle(
                color: OxColors.textSecondary,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.4,
              ),
            ),
            const Spacer(),
            IconButton(
              key: const ValueKey('play_fullscreen_toggle'),
              tooltip: 'Fullscreen turntable',
              onPressed: onFullscreen,
              icon: const Icon(
                Icons.fullscreen_rounded,
                color: OxColors.textSecondary,
                size: 24,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _BottomPlaySection extends StatelessWidget {
  const _BottomPlaySection({
    required this.song,
    required this.effectiveProgress,
    required this.displayPosition,
    required this.safeRemaining,
    required this.userQueuedCount,
    required this.onOpenQueue,
    required this.onAddToPlaylist,
  });

  final Song? song;
  final double effectiveProgress;
  final Duration displayPosition;
  final Duration safeRemaining;
  final int userQueuedCount;
  final VoidCallback onOpenQueue;
  final VoidCallback? onAddToPlaylist;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (song != null) ...[
          Text(
            song!.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: OxColors.textPrimary,
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            song!.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: OxColors.textSecondary,
              fontSize: 15,
            ),
          ),
        ],
        const SizedBox(height: 20),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(
            value: effectiveProgress,
            minHeight: 2.5,
            backgroundColor: OxColors.border,
            color: OxColors.accent,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              formatDuration(displayPosition),
              style: const TextStyle(
                color: OxColors.textSecondary,
                fontSize: 12,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            Text(
              '-${formatDuration(safeRemaining)}',
              style: const TextStyle(
                color: OxColors.textSecondary,
                fontSize: 12,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            IconButton(
              tooltip: 'Queue',
              onPressed: onOpenQueue,
              icon: Stack(
                clipBehavior: Clip.none,
                children: [
                  const Icon(
                    Icons.queue_music_rounded,
                    color: OxColors.textSecondary,
                    size: 24,
                  ),
                  if (userQueuedCount > 0)
                    Positioned(
                      right: -4,
                      top: -3,
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: const BoxDecoration(
                          color: OxColors.accent,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Add to Playlist',
              onPressed: onAddToPlaylist,
              icon: const Icon(
                Icons.playlist_add_rounded,
                color: OxColors.textSecondary,
                size: 25,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
