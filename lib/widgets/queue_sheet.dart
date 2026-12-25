import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/providers/providers.dart';
import '../core/theme/ox_theme.dart';
import '../data/services/player_service.dart';
import 'artwork_view.dart';

/// Opens the live, drag-and-drop reorderable Queue modal sheet from any page.
Future<void> showQueueSheet(BuildContext context, WidgetRef ref) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => const _OxQueueSheet(),
  );
}

class _OxQueueSheet extends ConsumerWidget {
  const _OxQueueSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playback = ref.watch(playbackProvider);
    final service = ref.read(playerServiceProvider);
    final entries = playback.entries;
    final upNextCount = playback.upNextCount;

    final remainingMs = entries
        .skip(playback.currentIndex >= 0 ? playback.currentIndex : 0)
        .fold<int>(0, (sum, e) => sum + e.song.duration.inMilliseconds);
    final remainingDur = Duration(milliseconds: remainingMs);

    final sheetHeight = MediaQuery.sizeOf(context).height * 0.80;

    return SafeArea(
      child: SizedBox(
        height: sheetHeight,
        child: Column(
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
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Queue (${entries.length})',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        if (entries.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            '$upNextCount up next'
                            '${remainingDur > Duration.zero ? ' · ${_formatTotalTime(remainingDur)}' : ''}',
                            style: const TextStyle(
                              color: OxColors.textSecondary,
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (upNextCount > 0)
                    TextButton(
                      onPressed: service.clearUpcomingQueue,
                      child: const Text(
                        'Clear Up Next',
                        style: TextStyle(
                          color: OxColors.accent,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            // Queue control pills: Shuffle, Repeat, Sleep Timer.
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  _QueueModePill(
                    icon: Icons.shuffle_rounded,
                    label: playback.shuffleEnabled ? 'Shuffle On' : 'Shuffle',
                    active: playback.shuffleEnabled,
                    onTap: entries.isEmpty
                        ? null
                        : () {
                            service.toggleShuffle();
                            final nextShuffle = service.shuffleEnabled;
                            final ctxId = playback.contextId;
                            if (ctxId == 'all_songs') {
                              ref
                                  .read(profileProvider.notifier)
                                  .setAllSongsShuffle(nextShuffle);
                            } else if (ctxId != null && ctxId.isNotEmpty) {
                              ref
                                  .read(playlistDaoProvider)
                                  .setPlaylistShuffle(ctxId, nextShuffle);
                            }
                          },
                  ),
                  const SizedBox(width: 8),
                  _QueueModePill(
                    icon: playback.repeatMode == OxRepeatMode.one
                        ? Icons.repeat_one_rounded
                        : Icons.repeat_rounded,
                    label: switch (playback.repeatMode) {
                      OxRepeatMode.off => 'Repeat Off',
                      OxRepeatMode.all => 'Repeat All',
                      OxRepeatMode.one => 'Repeat One',
                    },
                    active: playback.repeatMode != OxRepeatMode.off,
                    onTap: service.cycleRepeatMode,
                  ),
                  const SizedBox(width: 8),
                  _QueueModePill(
                    icon: Icons.bedtime_outlined,
                    label: _sleepLabel(playback),
                    active: playback.sleepAfterCurrentTrack ||
                        playback.sleepTimerRemaining != null,
                    onTap: () => _showSleepTimerSheet(context, ref),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            Expanded(
              child: entries.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: 32),
                        child: Text(
                          'Queue is empty.\nSwipe left or right on any song to queue upcoming tracks.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: OxColors.textSecondary,
                            fontSize: 13.5,
                            height: 1.5,
                          ),
                        ),
                      ),
                    )
                  : ReorderableListView.builder(
                      padding: EdgeInsets.only(
                        top: 6,
                        bottom: MediaQuery.paddingOf(context).bottom + 16,
                      ),
                      buildDefaultDragHandles: false,
                      itemCount: entries.length,
                      onReorderItem: (oldIndex, newIndex) {
                        service.reorderQueue(
                          oldIndex,
                          newIndex,
                          adjustNewIndex: false,
                        );
                      },
                      itemBuilder: (context, index) {
                        final entry = entries[index];
                        final song = entry.song;
                        final isCurrent = index == playback.currentIndex;
                        final isHistory = playback.currentIndex >= 0 &&
                            index < playback.currentIndex;
                        final isPriority = entry.isUserQueued && !isHistory && !isCurrent;

                        return Material(
                          key: ValueKey(entry.uid),
                          color: isCurrent
                              ? OxColors.accent.withValues(alpha: 0.08)
                              : Colors.transparent,
                          child: ListTile(
                            contentPadding: const EdgeInsets.fromLTRB(20, 2, 10, 2),
                            leading: Opacity(
                              opacity: isHistory ? 0.45 : 1.0,
                              child: ArtworkView(
                                artworkPath: song.artworkPath,
                                size: 44,
                                borderRadius: 8,
                              ),
                            ),
                            title: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    song.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: isCurrent
                                          ? OxColors.accent
                                          : (isHistory
                                              ? OxColors.textSecondary
                                              : OxColors.textPrimary),
                                      fontWeight: isCurrent
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                    ),
                                  ),
                                ),
                                if (isPriority) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: OxColors.accentSoft,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Text(
                                      'QUEUED',
                                      style: TextStyle(
                                        color: OxColors.accent,
                                        fontSize: 9,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 0.6,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            subtitle: Text(
                              song.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isHistory
                                    ? OxColors.textMuted
                                    : OxColors.textSecondary,
                                fontSize: 12.5,
                              ),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (isCurrent)
                                  const Padding(
                                    padding: EdgeInsets.only(right: 4),
                                    child: Icon(
                                      Icons.graphic_eq_rounded,
                                      color: OxColors.accent,
                                      size: 20,
                                    ),
                                  )
                                else
                                  IconButton(
                                    tooltip: 'Remove from queue',
                                    iconSize: 18,
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () =>
                                        service.removeQueueEntryAt(index),
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      color: OxColors.textMuted,
                                    ),
                                  ),
                                ReorderableDragStartListener(
                                  index: index,
                                  child: const Padding(
                                    padding: EdgeInsets.all(8),
                                    child: Icon(
                                      Icons.drag_handle_rounded,
                                      color: OxColors.textSecondary,
                                      size: 20,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            onTap: () => service.jumpToQueueIndex(index),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  static String _sleepLabel(OxPlaybackSnapshot playback) {
    if (playback.sleepAfterCurrentTrack) return 'End of Track';
    final rem = playback.sleepTimerRemaining;
    if (rem != null) {
      return 'Sleep ${formatDuration(rem)}';
    }
    return 'Sleep Timer';
  }

  static String _formatTotalTime(Duration d) {
    final hours = d.inHours;
    final mins = d.inMinutes.remainder(60);
    if (hours > 0) return '${hours}h ${mins}m';
    if (mins > 0) return '$mins min';
    return '${d.inSeconds}s';
  }

  Future<void> _showSleepTimerSheet(BuildContext context, WidgetRef ref) async {
    final service = ref.read(playerServiceProvider);
    final current = ref.read(playbackProvider);
    final hasActive = current.sleepAfterCurrentTrack ||
        current.sleepTimerRemaining != null;

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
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
                const SizedBox(height: 14),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    'Sleep Timer',
                    style: TextStyle(
                      color: OxColors.textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                for (final mins in [10, 15, 30, 45, 60])
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    title: Text(
                      '$mins minutes',
                      style: const TextStyle(color: OxColors.textPrimary),
                    ),
                    onTap: () {
                      service.setSleepTimer(Duration(minutes: mins));
                      Navigator.of(ctx).pop();
                    },
                  ),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                  title: const Text(
                    'End of current track',
                    style: TextStyle(color: OxColors.textPrimary),
                  ),
                  onTap: () {
                    service.setSleepTimer(null, afterCurrentTrack: true);
                    Navigator.of(ctx).pop();
                  },
                ),
                if (hasActive)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    title: const Text(
                      'Turn Off Timer',
                      style: TextStyle(color: OxColors.accent),
                    ),
                    onTap: () {
                      service.cancelSleepTimer();
                      Navigator.of(ctx).pop();
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _QueueModePill extends StatelessWidget {
  const _QueueModePill({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: active ? OxColors.accentSoft : OxColors.surfaceElevated,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: active
                ? OxColors.accent.withValues(alpha: 0.65)
                : OxColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: active ? OxColors.accent : OxColors.textSecondary,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: active ? OxColors.accent : OxColors.textPrimary,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
