import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/ox_constants.dart';
import '../../core/providers/providers.dart';
import '../../core/theme/ox_theme.dart';
import '../../data/models/playlist.dart';
import '../../data/models/song.dart';
import '../../widgets/artwork_view.dart';
import '../../widgets/playlist_picker_sheet.dart';
import '../../widgets/queue_sheet.dart';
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
    final playback = ref.watch(playbackProvider);

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 12, 14),
            child: Row(
              children: [
                const Expanded(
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
                IconButton(
                  tooltip: 'Queue',
                  onPressed: () => showQueueSheet(context, ref),
                  icon: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      const Icon(
                        Icons.queue_music_rounded,
                        color: OxColors.textPrimary,
                      ),
                      if (playback.userQueuedCount > 0)
                        Positioned(
                          right: -3,
                          top: -2,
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
              ],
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
                final tracks = playlist.songIds
                    .map((id) => songsById[id])
                    .whereType<Song>()
                    .toList();
                final count = tracks.length;
                final totalDur = tracks.fold<Duration>(
                  Duration.zero,
                  (sum, s) => sum + s.duration,
                );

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
                  onLongPress: () => _showPlaylistActions(
                    context,
                    ref,
                    playlist,
                    tracks,
                  ),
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
                                '$count ${count == 1 ? 'song' : 'songs'}'
                                '${totalDur > Duration.zero ? ' · ${_formatDur(totalDur)}' : ''}',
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

  static String _formatDur(Duration d) {
    final hours = d.inHours;
    final mins = d.inMinutes.remainder(60);
    if (hours > 0) return '${hours}h ${mins}m';
    if (mins > 0) return '$mins min';
    return '${d.inSeconds}s';
  }

  Future<void> _showPlaylistActions(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
    List<Song> tracks,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 16),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: OxColors.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (tracks.isNotEmpty) ...[
                    ListTile(
                      leading: const Icon(
                        Icons.play_arrow_rounded,
                        color: OxColors.textPrimary,
                      ),
                      title: const Text(
                        'Play Playlist',
                        style: TextStyle(color: OxColors.textPrimary),
                      ),
                      onTap: () async {
                        Navigator.of(ctx).pop();
                        await ref
                            .read(playerServiceProvider)
                            .playSongList(tracks, initialIndex: 0);
                        onOpenPlay();
                      },
                    ),
                    ListTile(
                      leading: const Icon(
                        Icons.shuffle_rounded,
                        color: OxColors.textPrimary,
                      ),
                      title: const Text(
                        'Shuffle Play',
                        style: TextStyle(color: OxColors.textPrimary),
                      ),
                      onTap: () async {
                        Navigator.of(ctx).pop();
                        await ref
                            .read(playerServiceProvider)
                            .playSongList(tracks, shuffle: true);
                        onOpenPlay();
                      },
                    ),
                    ListTile(
                      leading: const Icon(
                        Icons.queue_play_next_rounded,
                        color: OxColors.textPrimary,
                      ),
                      title: const Text(
                        'Play Next',
                        style: TextStyle(color: OxColors.textPrimary),
                      ),
                      onTap: () async {
                        Navigator.of(ctx).pop();
                        await ref
                            .read(playerServiceProvider)
                            .enqueueNext(tracks);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Playing next: ${playlist.name}'),
                            ),
                          );
                        }
                      },
                    ),
                    ListTile(
                      leading: const Icon(
                        Icons.add_to_queue_rounded,
                        color: OxColors.textPrimary,
                      ),
                      title: const Text(
                        'Add to Queue',
                        style: TextStyle(color: OxColors.textPrimary),
                      ),
                      onTap: () async {
                        Navigator.of(ctx).pop();
                        await ref
                            .read(playerServiceProvider)
                            .enqueueLast(tracks);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Queued ${playlist.name}'),
                            ),
                          );
                        }
                      },
                    ),
                  ],
                  ListTile(
                    leading: const Icon(
                      Icons.copy_rounded,
                      color: OxColors.textPrimary,
                    ),
                    title: const Text(
                      'Duplicate Playlist',
                      style: TextStyle(color: OxColors.textPrimary),
                    ),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      final copyName = await showOxTextPromptDialog(
                        context,
                        title: 'Duplicate Playlist',
                        hintText: 'Playlist name',
                        confirmLabel: 'Duplicate',
                        initialText: '${playlist.name} Copy',
                      );
                      if (copyName != null && copyName.isNotEmpty) {
                        await ref
                            .read(playlistDaoProvider)
                            .duplicatePlaylist(playlist.id, copyName);
                      }
                    },
                  ),
                  ListTile(
                    leading: const Icon(
                      Icons.edit_outlined,
                      color: OxColors.textPrimary,
                    ),
                    title: const Text(
                      'Rename Playlist',
                      style: TextStyle(color: OxColors.textPrimary),
                    ),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      final newName = await showOxTextPromptDialog(
                        context,
                        title: 'Rename Playlist',
                        hintText: 'Playlist name',
                        confirmLabel: 'Save',
                        initialText: playlist.name,
                      );
                      if (newName != null && newName.isNotEmpty) {
                        await ref
                            .read(playlistDaoProvider)
                            .renamePlaylist(playlist.id, newName);
                      }
                    },
                  ),
                  ListTile(
                    leading: const Icon(
                      Icons.delete_outline_rounded,
                      color: OxColors.accent,
                    ),
                    title: const Text(
                      'Delete Playlist',
                      style: TextStyle(color: OxColors.accent),
                    ),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      await ref
                          .read(playlistDaoProvider)
                          .deletePlaylist(playlist.id);
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
