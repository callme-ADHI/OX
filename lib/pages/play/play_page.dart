import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/providers.dart';
import '../../core/theme/ox_theme.dart';
import '../../data/models/song.dart';
import '../../widgets/artwork_view.dart';
import '../../widgets/playlist_picker_sheet.dart';
import '../../widgets/vinyl_disk.dart';

class PlayPage extends ConsumerStatefulWidget {
  const PlayPage({super.key});

  @override
  ConsumerState<PlayPage> createState() => _PlayPageState();
}

class _PlayPageState extends ConsumerState<PlayPage> {
  double _dragOffsetY = 0.0;

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    final next = _dragOffsetY + details.delta.dy;
    setState(() {
      _dragOffsetY = next < 0 ? 0.0 : next;
    });
  }

  void _handleVerticalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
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

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: GestureDetector(
        onVerticalDragUpdate: _handleVerticalDragUpdate,
        onVerticalDragEnd: _handleVerticalDragEnd,
        child: Transform.translate(
          offset: Offset(0, _dragOffsetY),
          child: Opacity(
            opacity: dismissOpacity,
            child: Container(
              color: OxColors.background,
            child: SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final diskSize = math
                      .min(
                        math.min(
                          constraints.maxWidth * 0.72,
                          constraints.maxHeight * 0.38,
                        ),
                        300.0,
                      )
                      .clamp(160.0, 300.0);

                  return SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight,
                      ),
                      child: IntrinsicHeight(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Column(
                            children: [
                              const SizedBox(height: 6),
                              // Top collapse indicator & header.
                              Container(
                                width: 38,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: OxColors.border,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  IconButton(
                                    onPressed: () =>
                                        Navigator.of(context).pop(),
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
                                  const SizedBox(width: 48),
                                ],
                              ),

                              const Spacer(flex: 2),

                              // Gesture-only realistic Vinyl Disk: tap to play/pause, swipe L/R to skip,
                              // rotate smoothly to scrub forward/back.
                              if (song != null)
                                VinylDisk(
                                  songId: song.id,
                                  albumArtUrl: song.artworkPath,
                                  isPlaying: playback.isPlaying,
                                  currentPosition: displayPosition,
                                  duration: totalDuration,
                                  hapticsEnabled: profile.hapticsEnabled,
                                  size: diskSize,
                                  onSeekRelative: (delta) => service.seekRelative(
                                    delta.inMicroseconds / 1000000.0,
                                  ),
                                  onTogglePlay: service.togglePlayPause,
                                  onSkipNext: () => service.next(),
                                  onSkipPrevious: service.previous,
                                )
                              else
                                SizedBox(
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

                              const Spacer(flex: 2),

                              // Title + Artist.
                              if (song != null) ...[
                                Text(
                                  song.title,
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
                                  song.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: OxColors.textSecondary,
                                    fontSize: 15,
                                  ),
                                ),
                              ],

                              const SizedBox(height: 22),

                              // Non-interactive accent progress line synced with playback.
                              ClipRRect(
                                borderRadius: BorderRadius.circular(2),
                                child: LinearProgressIndicator(
                                  value: effectiveProgress,
                                  minHeight: 2.5,
                                  backgroundColor: OxColors.border,
                                  color: OxColors.accent,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    formatDuration(displayPosition),
                                    style: const TextStyle(
                                      color: OxColors.textSecondary,
                                      fontSize: 12,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    '-${formatDuration(safeRemaining)}',
                                    style: const TextStyle(
                                      color: OxColors.textSecondary,
                                      fontSize: 12,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),

                              const Spacer(flex: 2),

                              // Bottom affordances: Queue & Add to Playlist.
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  IconButton(
                                    tooltip: 'Queue',
                                    onPressed: () =>
                                        _showQueueSheet(context, ref),
                                    icon: const Icon(
                                      Icons.queue_music_rounded,
                                      color: OxColors.textSecondary,
                                      size: 24,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Add to Playlist',
                                    onPressed: song == null
                                        ? null
                                        : () => showAddToPlaylistSheet(
                                              context,
                                              ref,
                                              song,
                                            ),
                                    icon: const Icon(
                                      Icons.playlist_add_rounded,
                                      color: OxColors.textSecondary,
                                      size: 25,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        ),
      ),
    );
  }

  Future<void> _showQueueSheet(BuildContext context, WidgetRef ref) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return Consumer(
          builder: (context, sheetRef, _) {
            final playback = sheetRef.watch(playbackProvider);
            final queue = playback.queue;
            return SafeArea(
              child: DraggableScrollableSheet(
                initialChildSize: 0.55,
                minChildSize: 0.35,
                maxChildSize: 0.85,
                expand: false,
                builder: (context, scrollController) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 12),
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: OxColors.border,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          'Up Next (${queue.length})',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: queue.isEmpty
                            ? const Center(
                                child: Text(
                                  'Queue is empty',
                                  style: TextStyle(color: OxColors.textSecondary),
                                ),
                              )
                            : ListView.builder(
                                controller: scrollController,
                                itemCount: queue.length,
                                itemBuilder: (context, index) {
                                  final Song item = queue[index];
                                  final isCurrent =
                                      index == playback.currentIndex;
                                  return ListTile(
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 20,
                                      vertical: 2,
                                    ),
                                    leading: ArtworkView(
                                      artworkPath: item.artworkPath,
                                      size: 44,
                                      borderRadius: 8,
                                    ),
                                    title: Text(
                                      item.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: isCurrent
                                            ? OxColors.accent
                                            : OxColors.textPrimary,
                                        fontWeight: isCurrent
                                            ? FontWeight.w600
                                            : FontWeight.w500,
                                      ),
                                    ),
                                    subtitle: Text(
                                      item.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: OxColors.textSecondary,
                                        fontSize: 12.5,
                                      ),
                                    ),
                                    trailing: isCurrent
                                        ? const Icon(
                                            Icons.graphic_eq_rounded,
                                            color: OxColors.accent,
                                            size: 20,
                                          )
                                        : null,
                                    onTap: () {
                                      ref
                                          .read(playerServiceProvider)
                                          .jumpToQueueIndex(index);
                                      Navigator.of(ctx).pop();
                                    },
                                  );
                                },
                              ),
                      ),
                    ],
                  );
                },
              ),
            );
          },
        );
      },
    );
  }
}
