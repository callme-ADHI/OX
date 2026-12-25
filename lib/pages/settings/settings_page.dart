import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/ox_constants.dart';
import '../../core/providers/providers.dart';
import '../../core/theme/ox_theme.dart';
import '../../data/models/app_profile.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(profileProvider);
    final songs = ref.watch(allSongsProvider).value ?? const [];
    final playlists = ref.watch(playlistsProvider).value ?? const [];

    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
          20,
          20,
          20,
          OxConstants.listBottomClearance,
        ),
        children: [
          const Text(
            'Settings',
            style: TextStyle(
              color: OxColors.textPrimary,
              fontSize: 30,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.9,
            ),
          ),
          const SizedBox(height: 24),

          const _SectionHeader('NAVIGATION BAR'),
          const SizedBox(height: 10),
          Material(
            color: OxColors.surface,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final style in OxNavStyle.values) ...[
                  if (style != OxNavStyle.values.first)
                    const Divider(height: 1),
                  ListTile(
                    key: ValueKey('settings_nav_${style.storageKey}'),
                    leading: Icon(
                      style == OxNavStyle.normal
                          ? Icons.view_agenda_outlined
                          : Icons.track_changes_rounded,
                      color: profile.navStyle == style
                          ? OxColors.accent
                          : OxColors.textSecondary,
                    ),
                    title: Text(
                      style.label,
                      style: const TextStyle(
                        color: OxColors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    subtitle: Text(
                      style == OxNavStyle.normal
                          ? 'Classic bottom tab bar (default)'
                          : 'Hold bottom edge and drag along radial arc',
                      style: const TextStyle(
                        color: OxColors.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                    trailing: Icon(
                      profile.navStyle == style
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded,
                      color: profile.navStyle == style
                          ? OxColors.accent
                          : OxColors.textMuted,
                    ),
                    onTap: () {
                      ref.read(profileProvider.notifier).setNavStyle(style);
                    },
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 28),
          const _SectionHeader('TACTILE & NAVIGATION'),
          const SizedBox(height: 10),
          Material(
            color: OxColors.surface,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text(
                    'Radial Haptics',
                    style: TextStyle(
                      color: OxColors.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  subtitle: const Text(
                    'Tactile pulse when holding and selecting radial destinations',
                    style: TextStyle(
                      color: OxColors.textSecondary,
                      fontSize: 12.5,
                    ),
                  ),
                  value: profile.hapticsEnabled,
                  onChanged: (v) {
                    ref.read(profileProvider.notifier).setHapticsEnabled(v);
                  },
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text(
                    'Radial Detent Tick',
                    style: TextStyle(
                      color: OxColors.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  subtitle: const Text(
                    'Subtle mechanical click sound across arc slots',
                    style: TextStyle(
                      color: OxColors.textSecondary,
                      fontSize: 12.5,
                    ),
                  ),
                  value: profile.radialSoundEnabled,
                  onChanged: (v) {
                    ref.read(profileProvider.notifier).setRadialSoundEnabled(v);
                  },
                ),
              ],
            ),
          ),

          const SizedBox(height: 28),
          const _SectionHeader('LIBRARY'),
          const SizedBox(height: 10),
          Material(
            color: OxColors.surface,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                ListTile(
                  title: const Text(
                    'Library Tracks',
                    style: TextStyle(color: OxColors.textPrimary, fontSize: 15),
                  ),
                  trailing: Text(
                    '${songs.length}',
                    style: const TextStyle(
                      color: OxColors.textSecondary,
                      fontSize: 14,
                    ),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  title: const Text(
                    'Playlists',
                    style: TextStyle(color: OxColors.textPrimary, fontSize: 15),
                  ),
                  trailing: Text(
                    '${playlists.length}',
                    style: const TextStyle(
                      color: OxColors.textSecondary,
                      fontSize: 14,
                    ),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  title: const Text(
                    'Clear Download History',
                    style: TextStyle(color: OxColors.accent, fontSize: 15),
                  ),
                  onTap: () async {
                    await ref.read(downloadDaoProvider).clearHistory();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Cleared completed & failed history'),
                        ),
                      );
                    }
                  },
                ),
              ],
            ),
          ),

          const SizedBox(height: 28),
          const _SectionHeader('SOURCE & LEGAL NOTICE'),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: OxColors.surface,
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Text(
              'Ox extracts and stores audio locally on your device. Downloading '
              'streams from YouTube or third-party websites may be subject to '
              'copyright laws and platform Terms of Service in your region. '
              'Use the download tool strictly for personal, authorized, or '
              'royalty-free audio.',
              style: TextStyle(
                color: OxColors.textSecondary,
                fontSize: 12.5,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: OxColors.textSecondary,
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.1,
      ),
    );
  }
}
