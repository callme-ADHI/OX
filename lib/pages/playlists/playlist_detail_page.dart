import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/providers/providers.dart';
import '../../core/theme/ox_theme.dart';
import '../../data/models/playlist.dart';
import '../../data/models/song.dart';
import '../../widgets/artwork_view.dart';
import '../../widgets/playlist_picker_sheet.dart';

class PlaylistDetailPage extends ConsumerWidget {
  const PlaylistDetailPage({
    super.key,
    required this.playlistId,
    required this.onOpenPlay,
  });

  final String playlistId;
  final VoidCallback onOpenPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(playlistsProvider).value ?? const <Playlist>[];
    final Playlist? playlist = playlists.cast<Playlist?>().firstWhere(
          (p) => p?.id == playlistId,
          orElse: () => null,
        );

    final allSongs = ref.watch(allSongsProvider).value ?? const <Song>[];
    final songsById = {for (final s in allSongs) s.id: s};
    final activeSong = ref.watch(playbackProvider).currentSong;

    if (playlist == null) {
      return const Scaffold(
        backgroundColor: OxColors.background,
        body: Center(
          child: Text(
            'Playlist not found',
            style: TextStyle(color: OxColors.textSecondary),
          ),
        ),
      );
    }

    final tracks = playlist.songIds
        .map((id) => songsById[id])
        .whereType<Song>()
        .toList();

    return Scaffold(
      backgroundColor: OxColors.background,
      appBar: AppBar(
        backgroundColor: OxColors.background,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded),
            color: OxColors.surfaceElevated,
            onSelected: (value) async {
              switch (value) {
                case 'rename':
                  await _renamePlaylist(context, ref, playlist);
                case 'cover':
                  await _pickCustomCover(context, ref, playlist);
                case 'reset_cover':
                  await ref
                      .read(playlistDaoProvider)
                      .setCustomCover(playlist.id, null);
                case 'delete':
                  await _deletePlaylist(context, ref, playlist);
              }
            },
            itemBuilder: (ctx) => [
              const PopupMenuItem(
                value: 'rename',
                child: Text('Rename Playlist'),
              ),
              const PopupMenuItem(
                value: 'cover',
                child: Text('Set Custom Cover'),
              ),
              if (playlist.customCoverPath != null)
                const PopupMenuItem(
                  value: 'reset_cover',
                  child: Text('Use Auto 2×2 Collage'),
                ),
              const PopupMenuItem(
                value: 'delete',
                child: Text(
                  'Delete Playlist',
                  style: TextStyle(color: OxColors.accent),
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(
              children: [
                PlaylistCover(
                  playlist: playlist,
                  songsById: songsById,
                  size: 148,
                  borderRadius: 14,
                ),
                const SizedBox(height: 16),
                Text(
                  playlist.name,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: OxColors.textPrimary,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${tracks.length} ${tracks.length == 1 ? 'song' : 'songs'}',
                  style: const TextStyle(
                    color: OxColors.textSecondary,
                    fontSize: 13.5,
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: tracks.isEmpty
                            ? null
                            : () async {
                                await ref
                                    .read(playerServiceProvider)
                                    .playSongList(tracks, initialIndex: 0);
                                onOpenPlay();
                              },
                        icon: const Icon(
                          Icons.play_arrow_rounded,
                          color: OxColors.accent,
                        ),
                        label: const Text(
                          'Play All',
                          style: TextStyle(color: OxColors.accent),
                        ),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: OxColors.surface,
                          side: const BorderSide(color: OxColors.borderSubtle),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: tracks.isEmpty
                            ? null
                            : () async {
                                await ref
                                    .read(playerServiceProvider)
                                    .playSongList(
                                      tracks,
                                      initialIndex: 0,
                                      shuffle: true,
                                    );
                                onOpenPlay();
                              },
                        icon: const Icon(
                          Icons.shuffle_rounded,
                          color: OxColors.accent,
                          size: 20,
                        ),
                        label: const Text(
                          'Shuffle',
                          style: TextStyle(color: OxColors.accent),
                        ),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: OxColors.surface,
                          side: const BorderSide(color: OxColors.borderSubtle),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: tracks.isEmpty
                ? const Center(
                    child: Text(
                      'No tracks yet. Long-press any song in All Songs to add it here.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: OxColors.textSecondary,
                        fontSize: 13.5,
                      ),
                    ),
                  )
                : ReorderableListView.builder(
                    padding: EdgeInsets.only(
                      bottom: MediaQuery.paddingOf(context).bottom + 32,
                    ),
                    buildDefaultDragHandles: false,
                    itemCount: tracks.length,
                    onReorderItem: (oldIndex, newIndex) {
                      ref.read(playlistDaoProvider).reorderTracks(
                            playlist.id,
                            oldIndex,
                            newIndex,
                            adjustNewIndex: false,
                          );
                    },
                    itemBuilder: (context, index) {
                      final song = tracks[index];
                      final isActive = activeSong?.id == song.id;
                      return Dismissible(
                        key: ValueKey('pl_${playlist.id}_${song.id}'),
                        direction: DismissDirection.endToStart,
                        background: Container(
                          color: OxColors.accent.withValues(alpha: 0.2),
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.only(right: 24),
                          child: const Icon(
                            Icons.delete_outline_rounded,
                            color: OxColors.accent,
                          ),
                        ),
                        onDismissed: (_) {
                          ref
                              .read(playlistDaoProvider)
                              .removeSongAt(playlist.id, index);
                        },
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 4,
                          ),
                          leading: ArtworkView(
                            artworkPath: song.artworkPath,
                            size: 46,
                            borderRadius: 8,
                          ),
                          title: Text(
                            song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isActive
                                  ? OxColors.accent
                                  : OxColors.textPrimary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          subtitle: Text(
                            song.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: OxColors.textSecondary,
                              fontSize: 13,
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (song.duration > Duration.zero)
                                Text(
                                  formatDuration(song.duration),
                                  style: const TextStyle(
                                    color: OxColors.textSecondary,
                                    fontSize: 12.5,
                                  ),
                                ),
                              const SizedBox(width: 8),
                              ReorderableDragStartListener(
                                index: index,
                                child: const Padding(
                                  padding: EdgeInsets.all(6),
                                  child: Icon(
                                    Icons.drag_handle_rounded,
                                    color: OxColors.textMuted,
                                    size: 20,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          onTap: () async {
                            await ref.read(playerServiceProvider).playSongList(
                                  tracks,
                                  initialIndex: index,
                                );
                            onOpenPlay();
                          },
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _renamePlaylist(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
  ) async {
    final newName = await showOxTextPromptDialog(
      context,
      title: 'Rename Playlist',
      hintText: 'Playlist name',
      confirmLabel: 'Save',
      initialText: playlist.name,
    );
    if (newName != null && newName.isNotEmpty) {
      await ref.read(playlistDaoProvider).renamePlaylist(playlist.id, newName);
    }
  }

  Future<void> _pickCustomCover(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
  ) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 88,
      );
      if (picked == null) return;
      final docsDir = await getApplicationDocumentsDirectory();
      final coverDir = Directory(p.join(docsDir.path, 'ox_covers'));
      if (!await coverDir.exists()) {
        await coverDir.create(recursive: true);
      }
      final dest = File(
        p.join(coverDir.path, 'pl_${playlist.id}_${DateTime.now().millisecondsSinceEpoch}.jpg'),
      );
      await File(picked.path).copy(dest.path);
      await ref
          .read(playlistDaoProvider)
          .setCustomCover(playlist.id, dest.path);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not select cover image')),
        );
      }
    }
  }

  Future<void> _deletePlaylist(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Delete Playlist?',
          style: TextStyle(color: OxColors.textPrimary, fontSize: 18),
        ),
        content: Text(
          'Delete "${playlist.name}"? Songs remain in your library.',
          style: const TextStyle(color: OxColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text(
              'Cancel',
              style: TextStyle(color: OxColors.textSecondary),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      if (context.mounted) {
        Navigator.of(context).pop();
      }
      await ref.read(playlistDaoProvider).deletePlaylist(playlist.id);
    }
  }
}
