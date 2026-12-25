import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/providers/providers.dart';
import '../core/theme/ox_theme.dart';

/// Standard bottom navigation bar (default navigation style in Ox).
/// Users can switch between this normal bar and the radial gesture overlay
/// anytime in Settings.
class OxBottomNavBar extends ConsumerWidget {
  const OxBottomNavBar({super.key});

  static const List<({IconData icon, IconData activeIcon, String label})>
      _items = [
    (
      icon: Icons.home_outlined,
      activeIcon: Icons.home_rounded,
      label: 'Home',
    ),
    (
      icon: Icons.music_note_outlined,
      activeIcon: Icons.music_note_rounded,
      label: 'Songs',
    ),
    (
      icon: Icons.queue_music_outlined,
      activeIcon: Icons.queue_music_rounded,
      label: 'Playlists',
    ),
    (
      icon: Icons.download_outlined,
      activeIcon: Icons.download_rounded,
      label: 'Download',
    ),
    (
      icon: Icons.library_music_outlined,
      activeIcon: Icons.library_music_rounded,
      label: 'MP3',
    ),
    (
      icon: Icons.tune_rounded,
      activeIcon: Icons.tune_rounded,
      label: 'Settings',
    ),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentIndex = ref.watch(pageIndexProvider);
    final haptics = ref.watch(profileProvider).hapticsEnabled;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    return Container(
      key: const ValueKey('ox_normal_nav_bar'),
      height: 60 + bottomPad,
      padding: EdgeInsets.only(bottom: bottomPad),
      decoration: const BoxDecoration(
        color: OxColors.surface,
        border: Border(top: BorderSide(color: OxColors.borderSubtle)),
      ),
      child: Row(
        children: List.generate(_items.length, (i) {
          final item = _items[i];
          final selected = currentIndex == i;
          return Expanded(
            child: InkWell(
              key: ValueKey('normal_nav_tab_$i'),
              onTap: () {
                if (currentIndex == i) return;
                if (haptics) {
                  HapticFeedback.selectionClick();
                }
                ref.read(pageIndexProvider.notifier).setPage(i);
              },
              splashColor: Colors.transparent,
              highlightColor: Colors.transparent,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    selected ? item.activeIcon : item.icon,
                    size: 22,
                    color: selected ? OxColors.accent : OxColors.textSecondary,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color:
                          selected ? OxColors.accent : OxColors.textSecondary,
                      letterSpacing: -0.1,
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }
}
