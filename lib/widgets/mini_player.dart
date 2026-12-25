import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants/ox_constants.dart';
import '../core/providers/providers.dart';
import '../core/theme/ox_theme.dart';
import '../data/models/app_profile.dart';
import 'artwork_view.dart';
import 'queue_sheet.dart';

/// Persistent floating mini-player positioned cleanly above the bottom
/// navigation bar or radial zone. Tap or swipe up opens the full Play page.
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({
    super.key,
    required this.onOpenPlay,
    this.bottomOffset,
  });

  final VoidCallback onOpenPlay;
  final double? bottomOffset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playback = ref.watch(playbackProvider);
    final profile = ref.watch(profileProvider);
    final song = playback.currentSong;
    if (song == null) return const SizedBox.shrink();

    final mq = MediaQuery.of(context);
    if (mq.viewInsets.bottom > 40) return const SizedBox.shrink();

    final service = ref.read(playerServiceProvider);
    final haptics = profile.hapticsEnabled;
    final resolvedBottom = bottomOffset ??
        (profile.navStyle == OxNavStyle.normal
            ? 68.0 + mq.padding.bottom
            : OxConstants.miniPlayerBottomOffset + mq.padding.bottom * 0.65);

    return Positioned(
      left: 16,
      right: 16,
      bottom: resolvedBottom,
      child: GestureDetector(
        onTap: onOpenPlay,
        onVerticalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0) < -180) {
            onOpenPlay();
          }
        },
        onHorizontalDragEnd: (details) {
          final vx = details.primaryVelocity ?? 0;
          if (vx < -260) {
            if (haptics) HapticFeedback.selectionClick();
            service.next();
          } else if (vx > 260) {
            if (haptics) HapticFeedback.selectionClick();
            service.previous();
          }
        },
        child: Container(
          height: OxConstants.miniPlayerHeight,
          decoration: BoxDecoration(
            color: OxColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: OxColors.borderSubtle),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(left: 10, right: 6),
                  child: Row(
                    children: [
                      ArtworkView(
                        artworkPath: song.artworkPath,
                        size: 44,
                        borderRadius: 8,
                        iconSize: 20,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _MarqueeTitle(
                              text: song.title,
                              style: const TextStyle(
                                color: OxColors.textPrimary,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -0.2,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              song.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: OxColors.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('mini_player_queue_btn'),
                        tooltip: 'Queue',
                        onPressed: () => showQueueSheet(context, ref),
                        icon: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            const Icon(
                              Icons.queue_music_rounded,
                              color: OxColors.textSecondary,
                              size: 22,
                            ),
                            if (playback.userQueuedCount > 0)
                              Positioned(
                                right: -3,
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
                        key: const ValueKey('mini_player_play_pause'),
                        onPressed: () {
                          service.togglePlayPause();
                        },
                        icon: Icon(
                          playback.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: OxColors.textPrimary,
                          size: 28,
                        ),
                        tooltip: playback.isPlaying ? 'Pause' : 'Play',
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                height: 2,
                child: LinearProgressIndicator(
                  value: playback.progress,
                  backgroundColor: OxColors.track,
                  valueColor:
                      const AlwaysStoppedAnimation<Color>(OxColors.accent),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Smoothly scrolls overflowing track titles horizontally like Apple Music.
class _MarqueeTitle extends StatefulWidget {
  const _MarqueeTitle({
    required this.text,
    required this.style,
  });

  final String text;
  final TextStyle style;

  @override
  State<_MarqueeTitle> createState() => _MarqueeTitleState();
}

class _MarqueeTitleState extends State<_MarqueeTitle> {
  final ScrollController _scrollController = ScrollController();
  bool _animating = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _startLoop());
  }

  @override
  void didUpdateWidget(covariant _MarqueeTitle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => _startLoop());
    }
  }

  Future<void> _startLoop() async {
    if (_animating || !mounted || !_scrollController.hasClients) return;
    final maxExtent = _scrollController.position.maxScrollExtent;
    if (maxExtent <= 2) return;

    _animating = true;
    try {
      while (mounted && _scrollController.hasClients) {
        await Future<void>.delayed(const Duration(seconds: 2));
        if (!mounted || !_scrollController.hasClients) break;
        final extent = _scrollController.position.maxScrollExtent;
        if (extent <= 2) break;
        final ms = (extent * 28).round().clamp(1200, 9000);
        await _scrollController.animateTo(
          extent,
          duration: Duration(milliseconds: ms),
          curve: Curves.linear,
        );
        await Future<void>.delayed(const Duration(milliseconds: 1400));
        if (!mounted || !_scrollController.hasClients) break;
        await _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeOutCubic,
        );
      }
    } finally {
      _animating = false;
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      controller: _scrollController,
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      child: Text(
        widget.text,
        maxLines: 1,
        softWrap: false,
        style: widget.style,
      ),
    );
  }
}
