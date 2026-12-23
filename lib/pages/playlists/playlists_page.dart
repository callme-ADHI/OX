import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/ox_constants.dart';
import '../../core/providers/providers.dart';
import '../../core/theme/ox_theme.dart';
import '../../data/models/playlist.dart';
import '../../data/models/song.dart';
import '../../widgets/artwork_view.dart';
import '../../widgets/playlist_picker_sheet.dart';
import 'playlist_detail_page.dart';

class PlaylistsPage extends ConsumerWidget {
  const PlaylistsPage({
    super.key,
    required this.onOpenPlay,
  });

  final VoidCallback onOpenPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(playlistsProvider).value ?? const <Playlist>[];
    final songs = ref.watch(allSongsProvider).value ?? const <Song>[];
    final songsById = {for (final s in songs) s.id: s};

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 20, 20, 14),
            child: Text(
              'Playlists',
              style: TextStyle(
                color: OxColors.textPrimary,
                fontSize: 30,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.9,
              ),
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.only(
                bottom: OxConstants.listBottomClearance,
              ),
              itemCount: playlists.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return InkWell(
                    key: const ValueKey('new_playlist_row'),
                    onTap: () => showCreatePlaylistDialog(context, ref),
                    splashColor: OxColors.surfaceElevated,
                    highlightColor: Colors.transparent,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              color: OxColors.surface,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.add_rounded,
                              color: OxColors.accent,
                              size: 26,
                            ),
                          ),
                          const SizedBox(width: 16),
                          const Expanded(
                            child: Text(
                              'New Playlist',
                              style: TextStyle(
                                color: OxColors.textPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                                letterSpacing: -0.2,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                final playlist = playlists[index - 1];
                final count = playlist.songIds.length;
                return InkWell(
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => PlaylistDetailPage(
                          playlistId: playlist.id,
                          onOpenPlay: onOpenPlay,
                        ),
                      ),
                    );
                  },
                  splashColor: OxColors.surfaceElevated,
                  highlightColor: Colors.transparent,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        PlaylistCover(
                          playlist: playlist,
                          songsById: songsById,
                          size: 56,
                          borderRadius: 10,
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                playlist.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: OxColors.textPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                  letterSpacing: -0.2,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '$count ${count == 1 ? 'song' : 'songs'}',
                                style: const TextStyle(
                                  color: OxColors.textSecondary,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(
                          Icons.chevron_right_rounded,
                          color: OxColors.textSecondary,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
