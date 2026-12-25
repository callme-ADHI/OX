import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/providers/providers.dart';
import '../core/theme/ox_theme.dart';
import '../data/models/song.dart';
import 'queue_sheet.dart';

/// Wraps a song row with non-destructive left/right swipe-to-queue gestures:
/// - Swipe Right (`startToEnd`) -> Play Next (priority top of Up Next)
/// - Swipe Left (`endToStart`) -> Add to Queue (end of user priority queue)
///
/// The row springs cleanly back into place via `confirmDismiss: false`.
class QueueableSongTile extends ConsumerWidget {
  const QueueableSongTile({
    super.key,
    required this.swipeKey,
    required this.song,
    required this.child,
    this.enabled = true,
  });

  final Key swipeKey;
  final Song song;
  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!enabled) return child;

    return Dismissible(
      key: swipeKey,
      direction: DismissDirection.horizontal,
      dragStartBehavior: DragStartBehavior.down,
      behavior: HitTestBehavior.opaque,
      dismissThresholds: const {
        DismissDirection.startToEnd: 0.18,
        DismissDirection.endToStart: 0.18,
      },
      background: Container(
        color: OxColors.accent.withValues(alpha: 0.16),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 24),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.queue_play_next_rounded,
              color: OxColors.accent,
              size: 20,
            ),
            SizedBox(width: 8),
            Text(
              'Play Next',
              style: TextStyle(
                color: OxColors.accent,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
      secondaryBackground: Container(
        color: OxColors.surfaceElevated,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Add to Queue',
              style: TextStyle(
                color: OxColors.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            SizedBox(width: 8),
            Icon(
              Icons.add_to_queue_rounded,
              color: OxColors.accent,
              size: 20,
            ),
          ],
        ),
      ),
      confirmDismiss: (direction) async {
        final service = ref.read(playerServiceProvider);
        final haptics = ref.read(profileProvider).hapticsEnabled;
        if (haptics) {
          unawaited(HapticFeedback.lightImpact());
        }

        final isPlayNext = direction == DismissDirection.startToEnd;
        if (isPlayNext) {
          await service.enqueueNext([song]);
        } else {
          await service.enqueueLast([song]);
        }

        if (context.mounted) {
          final messenger = ScaffoldMessenger.of(context);
          messenger.hideCurrentSnackBar();
          final controller = messenger.showSnackBar(
            SnackBar(
              content: Text(
                isPlayNext
                    ? 'Playing next: ${song.title}'
                    : 'Queued: ${song.title}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              duration: const Duration(seconds: 3),
              action: SnackBarAction(
                label: 'Queue',
                textColor: OxColors.accent,
                onPressed: () => showQueueSheet(context, ref),
              ),
            ),
          );
          Timer(const Duration(seconds: 4), () {
            try {
              controller.close();
            } catch (_) {}
          });
        }
        return false;
      },
      child: child,
    );
  }
}
