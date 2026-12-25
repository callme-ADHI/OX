import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/providers/providers.dart';
import '../../core/theme/ox_theme.dart';
import '../../data/models/playlist.dart';
import '../../data/models/song.dart';
import '../../widgets/artwork_view.dart';
import '../../widgets/mini_player.dart';
import '../../widgets/playlist_picker_sheet.dart';
import '../../widgets/queue_sheet.dart';
import '../../widgets/queueable_song_tile.dart';
import '../../widgets/song_tile.dart';

class PlaylistDetailPage extends ConsumerStatefulWidget {
  const PlaylistDetailPage({
    super.key,
    required this.playlistId,
    required this.onOpenPlay,
  });

  final String playlistId;
  final VoidCallback onOpenPlay;

  @override
  ConsumerState<PlaylistDetailPage> createState() => _PlaylistDetailPageState();
}

class _PlaylistDetailPageState extends ConsumerState<PlaylistDetailPage> {
  bool _selectionMode = false;
  bool _searchExpanded = false;
  String _searchQuery = '';
  final Set<String> _selectedIds = <String>{};
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _setSelectionMode(bool active, {String? initialSongId}) {
    setState(() {
      _selectionMode = active;
      _selectedIds.clear();
      if (active && initialSongId != null) {
        _selectedIds.add(initialSongId);
      }
    });
  }

  void _toggleSearch() {
    setState(() {
      _searchExpanded = !_searchExpanded;
      if (!_searchExpanded) {
        _searchCtrl.clear();
        _searchQuery = '';
      }
    });
    if (_searchExpanded) {
      _searchFocus.requestFocus();
    }
  }

  void _toggleSelectId(String id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final playlists = ref.watch(playlistsProvider).value ?? const <Playlist>[];
    final Playlist? playlist = playlists.cast<Playlist?>().firstWhere(
          (pl) => pl?.id == widget.playlistId,
          orElse: () => null,
        );

    final allSongs = ref.watch(allSongsProvider).value ?? const <Song>[];
    final songsById = {for (final s in allSongs) s.id: s};
    final playback = ref.watch(playbackProvider);
    final activeSong = playback.currentSong;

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

    final q = _searchQuery.trim().toLowerCase();
    final visibleTracks = q.isEmpty
        ? tracks
        : tracks
            .where(
              (s) =>
                  s.title.toLowerCase().contains(q) ||
                  s.artist.toLowerCase().contains(q),
            )
            .toList();

    final trackIdSet = visibleTracks.map((s) => s.id).toSet();
    final activeSelectedIds = _selectedIds.where(trackIdSet.contains).toSet();
    final selectedSongs =
        visibleTracks.where((s) => activeSelectedIds.contains(s.id)).toList();
    final allSelected =
        visibleTracks.isNotEmpty && activeSelectedIds.length == visibleTracks.length;

    final totalDuration = tracks.fold<Duration>(
      Duration.zero,
      (sum, s) => sum + s.duration,
    );

    return Scaffold(
      backgroundColor: OxColors.background,
      appBar: _selectionMode
          ? AppBar(
              backgroundColor: OxColors.background,
              leading: IconButton(
                tooltip: 'Cancel selection',
                icon: const Icon(Icons.close_rounded),
                onPressed: () => _setSelectionMode(false),
              ),
              title: Text(
                '${selectedSongs.length} selected',
                style: const TextStyle(
                  color: OxColors.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              actions: [
                TextButton(
                  onPressed: visibleTracks.isEmpty
                      ? null
                      : () {
                          setState(() {
                            if (allSelected) {
                              _selectedIds.clear();
                            } else {
                              _selectedIds
                                ..clear()
                                ..addAll(visibleTracks.map((s) => s.id));
                            }
                          });
                        },
                  child: Text(
                    allSelected ? 'Clear' : 'Select All',
                    style: const TextStyle(
                      color: OxColors.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            )
          : AppBar(
              backgroundColor: OxColors.background,
              leading: IconButton(
                icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
              actions: [
                IconButton(
                  key: const ValueKey('playlist_queue_btn'),
                  tooltip: 'Queue',
                  onPressed: () => showQueueSheet(context, ref),
                  icon: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      const Icon(Icons.queue_music_rounded),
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
                IconButton(
                  key: const ValueKey('playlist_add_songs_btn'),
                  tooltip: 'Add songs',
                  icon: const Icon(Icons.add_rounded),
                  onPressed: () =>
                      showAddSongsFromLibrarySheet(context, ref, playlist),
                ),
                IconButton(
                  key: const ValueKey('playlist_select_toggle'),
                  tooltip: 'Select multiple',
                  icon: const Icon(Icons.checklist_rounded),
                  onPressed: visibleTracks.isEmpty
                      ? null
                      : () => _setSelectionMode(true),
                ),
                IconButton(
                  tooltip: _searchExpanded ? 'Close search' : 'Search playlist',
                  icon: Icon(
                    _searchExpanded
                        ? Icons.close_rounded
                        : Icons.search_rounded,
                    color: _searchExpanded ? OxColors.accent : null,
                  ),
                  onPressed: _toggleSearch,
                ),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert_rounded),
                  color: OxColors.surfaceElevated,
                  onSelected: (value) async {
                    switch (value) {
                      case 'add_songs':
                        await showAddSongsFromLibrarySheet(
                          context,
                          ref,
                          playlist,
                        );
                      case 'play_next':
                        if (tracks.isNotEmpty) {
                          await ref
                              .read(playerServiceProvider)
                              .enqueueNext(tracks);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Playing next: ${playlist.name} (${tracks.length})',
                                ),
                              ),
                            );
                          }
                        }
                      case 'add_queue':
                        if (tracks.isNotEmpty) {
                          await ref
                              .read(playerServiceProvider)
                              .enqueueLast(tracks);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Queued ${tracks.length} songs from ${playlist.name}',
                                ),
                              ),
                            );
                          }
                        }
                      case 'sort':
                        await _showSortSheet(context, playlist, songsById);
                      case 'duplicate':
                        await _duplicatePlaylist(context, playlist);
                      case 'rename':
                        await _renamePlaylist(context, playlist);
                      case 'cover':
                        await _pickCustomCover(context, playlist);
                      case 'reset_cover':
                        await ref
                            .read(playlistDaoProvider)
                            .setCustomCover(playlist.id, null);
                      case 'delete':
                        await _deletePlaylist(context, playlist);
                    }
                  },
                  itemBuilder: (ctx) => [
                    const PopupMenuItem(
                      value: 'add_songs',
                      child: Text('Add Songs from Library'),
                    ),
                    if (tracks.isNotEmpty) ...[
                      const PopupMenuItem(
                        value: 'play_next',
                        child: Text('Play Next'),
                      ),
                      const PopupMenuItem(
                        value: 'add_queue',
                        child: Text('Add Playlist to Queue'),
                      ),
                      const PopupMenuItem(
                        value: 'sort',
                        child: Text('Sort Tracks…'),
                      ),
                    ],
                    const PopupMenuItem(
                      value: 'duplicate',
                      child: Text('Duplicate Playlist'),
                    ),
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
      body: Stack(
        children: [
          Column(
            children: [
          if (_searchExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
              child: TextField(
                controller: _searchCtrl,
                focusNode: _searchFocus,
                style: const TextStyle(color: OxColors.textPrimary),
                onChanged: (val) => setState(() => _searchQuery = val),
                decoration: InputDecoration(
                  hintText: 'Filter tracks in "${playlist.name}"',
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    color: OxColors.textSecondary,
                    size: 20,
                  ),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(
                            Icons.clear_rounded,
                            size: 18,
                            color: OxColors.textSecondary,
                          ),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                      : null,
                ),
              ),
            ),
          if (!_selectionMode)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
              child: Column(
                children: [
                  PlaylistCover(
                    playlist: playlist,
                    songsById: songsById,
                    size: 138,
                    borderRadius: 14,
                  ),
                  const SizedBox(height: 14),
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
                    '${tracks.length} ${tracks.length == 1 ? 'song' : 'songs'}'
                    '${totalDuration > Duration.zero ? ' · ${_formatTotalDuration(totalDuration)}' : ''}',
                    style: const TextStyle(
                      color: OxColors.textSecondary,
                      fontSize: 13.5,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('playlist_play_all_btn'),
                          onPressed: tracks.isEmpty
                              ? null
                              : () async {
                                  await ref
                                      .read(playlistDaoProvider)
                                      .setPlaylistShuffle(playlist.id, false);
                                  await ref
                                      .read(playerServiceProvider)
                                      .playSongList(
                                        tracks,
                                        initialIndex: 0,
                                        shuffle: false,
                                        contextId: playlist.id,
                                        contextTitle: playlist.name,
                                      );
                                  widget.onOpenPlay();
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
                            side:
                                const BorderSide(color: OxColors.borderSubtle),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('playlist_shuffle_btn'),
                          onPressed: tracks.isEmpty
                              ? null
                              : () async {
                                  final nextShuffle = !playlist.shuffleEnabled;
                                  await ref
                                      .read(playlistDaoProvider)
                                      .setPlaylistShuffle(
                                        playlist.id,
                                        nextShuffle,
                                      );
                                  await ref
                                      .read(playerServiceProvider)
                                      .toggleOrStartShuffle(
                                        tracks,
                                        contextId: playlist.id,
                                        contextTitle: playlist.name,
                                      );
                                },
                          icon: const Icon(
                            Icons.shuffle_rounded,
                            color: OxColors.textPrimary,
                            size: 20,
                          ),
                          label: const Text(
                            'Shuffle',
                            style: TextStyle(color: OxColors.textPrimary),
                          ),
                          style: OutlinedButton.styleFrom(
                            backgroundColor: playlist.shuffleEnabled
                                ? OxColors.accent
                                : OxColors.surface,
                            side: BorderSide(
                              color: playlist.shuffleEnabled
                                  ? OxColors.accent
                                  : OxColors.borderSubtle,
                            ),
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
            child: visibleTracks.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _searchExpanded && q.isNotEmpty
                                ? 'No matching songs in playlist'
                                : 'No tracks yet.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: OxColors.textSecondary,
                              fontSize: 14,
                            ),
                          ),
                          if (!_searchExpanded || q.isEmpty) ...[
                            const SizedBox(height: 14),
                            FilledButton.icon(
                              onPressed: () => showAddSongsFromLibrarySheet(
                                context,
                                ref,
                                playlist,
                              ),
                              icon: const Icon(Icons.add_rounded, size: 18),
                              label: const Text('Add Songs'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  )
                : ReorderableListView.builder(
                    padding: EdgeInsets.only(
                      bottom: MediaQuery.paddingOf(context).bottom +
                          (activeSong != null && !_selectionMode ? 104 : 32),
                    ),
                    buildDefaultDragHandles: false,
                    itemCount: visibleTracks.length,
                    onReorderItem: (oldIndex, newIndex) {
                      if (_searchExpanded && q.isNotEmpty) return;
                      ref.read(playlistDaoProvider).reorderTracks(
                            playlist.id,
                            oldIndex,
                            newIndex,
                            adjustNewIndex: false,
                          );
                    },
                    itemBuilder: (context, index) {
                      final song = visibleTracks[index];
                      final isActive = activeSong?.id == song.id;
                      final isSelected = activeSelectedIds.contains(song.id);
                      final playlistIndex = tracks.indexOf(song);

                      // Non-destructive swipe L/R queues for upcoming playback
                      // (swipe-right delete has been removed per spec; long-press
                      // opens Remove from Playlist / Delete / Queue options).
                      return QueueableSongTile(
                        key: ValueKey('pl_${playlist.id}_${song.id}'),
                        swipeKey:
                            ValueKey('pl_swipe_${playlist.id}_${song.id}'),
                        song: song,
                        enabled: !_selectionMode,
                        child: SongTile(
                          song: song,
                          isActive: isActive,
                          selectable: _selectionMode,
                          selected: isSelected,
                          trailing: _selectionMode
                              ? null
                              : Row(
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
                                    if (!_searchExpanded || q.isEmpty) ...[
                                      const SizedBox(width: 6),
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
                                  ],
                                ),
                          onTap: _selectionMode
                              ? () => _toggleSelectId(song.id)
                              : () async {
                                  await ref
                                      .read(playerServiceProvider)
                                      .playSongList(
                                        tracks,
                                        initialIndex: playlistIndex >= 0
                                            ? playlistIndex
                                            : 0,
                                        shuffle: playlist.shuffleEnabled,
                                        contextId: playlist.id,
                                        contextTitle: playlist.name,
                                      );
                                  widget.onOpenPlay();
                                },
                          onLongPress: _selectionMode
                              ? () => _toggleSelectId(song.id)
                              : () => _showTrackActions(
                                    context,
                                    playlist,
                                    song,
                                    tracks,
                                    playlistIndex >= 0 ? playlistIndex : 0,
                                  ),
                        ),
                      );
                    },
                  ),
          ),
          if (_selectionMode)
            _PlaylistSelectionDock(
              selectedCount: selectedSongs.length,
              onPlayNext: selectedSongs.isEmpty
                  ? null
                  : () async {
                      await ref
                          .read(playerServiceProvider)
                          .enqueueNext(selectedSongs);
                      _setSelectionMode(false);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Playing next: ${selectedSongs.length} ${selectedSongs.length == 1 ? 'track' : 'tracks'}',
                            ),
                          ),
                        );
                      }
                    },
              onAddToQueue: selectedSongs.isEmpty
                  ? null
                  : () async {
                      await ref
                          .read(playerServiceProvider)
                          .enqueueLast(selectedSongs);
                      _setSelectionMode(false);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Queued ${selectedSongs.length} ${selectedSongs.length == 1 ? 'track' : 'tracks'}',
                            ),
                          ),
                        );
                      }
                    },
              onAddToPlaylist: selectedSongs.isEmpty
                  ? null
                  : () async {
                      await showAddMultipleToPlaylistSheet(
                        context,
                        ref,
                        selectedSongs,
                      );
                      if (mounted) _setSelectionMode(false);
                    },
              onRemoveFromPlaylist: selectedSongs.isEmpty
                  ? null
                  : () async {
                      final removed = await ref
                          .read(playlistDaoProvider)
                          .removeSongsByIds(
                            playlist.id,
                            selectedSongs.map((s) => s.id).toSet(),
                          );
                      if (mounted) _setSelectionMode(false);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Removed $removed ${removed == 1 ? 'song' : 'songs'} from playlist',
                            ),
                          ),
                        );
                      }
                    },
              onDeleteFromLibrary: selectedSongs.isEmpty
                  ? null
                  : () async {
                      final deleted = await showDeleteSongsDialog(
                        context,
                        ref,
                        selectedSongs,
                      );
                      if (deleted && mounted) _setSelectionMode(false);
                    },
            ),
            ],
          ),
          if (!_selectionMode && activeSong != null)
            MiniPlayer(
              onOpenPlay: widget.onOpenPlay,
              bottomOffset: 12 + MediaQuery.paddingOf(context).bottom,
            ),
        ],
      ),
    );
  }

  Future<void> _showTrackActions(
    BuildContext context,
    Playlist playlist,
    Song song,
    List<Song> tracks,
    int index,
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
                  const SizedBox(height: 10),
                  ListTile(
                    leading: const Icon(
                      Icons.play_arrow_rounded,
                      color: OxColors.textPrimary,
                    ),
                    title: const Text(
                      'Play Now',
                      style: TextStyle(color: OxColors.textPrimary),
                    ),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      await ref
                          .read(playerServiceProvider)
                          .playSongList(tracks, initialIndex: index);
                      widget.onOpenPlay();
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
                          .enqueueNext([song]);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Playing next: ${song.title}')),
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
                          .enqueueLast([song]);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Queued: ${song.title}')),
                        );
                      }
                    },
                  ),
                  ListTile(
                    leading: const Icon(
                      Icons.checklist_rounded,
                      color: OxColors.textPrimary,
                    ),
                    title: const Text(
                      'Select Multiple',
                      style: TextStyle(color: OxColors.textPrimary),
                    ),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _setSelectionMode(true, initialSongId: song.id);
                    },
                  ),
                  ListTile(
                    leading: const Icon(
                      Icons.playlist_add_rounded,
                      color: OxColors.textPrimary,
                    ),
                    title: const Text(
                      'Add to Another Playlist',
                      style: TextStyle(color: OxColors.textPrimary),
                    ),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      showAddToPlaylistSheet(context, ref, song);
                    },
                  ),
                  if (index > 0)
                    ListTile(
                      leading: const Icon(
                        Icons.vertical_align_top_rounded,
                        color: OxColors.textPrimary,
                      ),
                      title: const Text(
                        'Move to Top',
                        style: TextStyle(color: OxColors.textPrimary),
                      ),
                      onTap: () async {
                        Navigator.of(ctx).pop();
                        await ref.read(playlistDaoProvider).reorderTracks(
                              playlist.id,
                              index,
                              0,
                              adjustNewIndex: false,
                            );
                      },
                    ),
                  if (index < tracks.length - 1)
                    ListTile(
                      leading: const Icon(
                        Icons.vertical_align_bottom_rounded,
                        color: OxColors.textPrimary,
                      ),
                      title: const Text(
                        'Move to Bottom',
                        style: TextStyle(color: OxColors.textPrimary),
                      ),
                      onTap: () async {
                        Navigator.of(ctx).pop();
                        await ref.read(playlistDaoProvider).reorderTracks(
                              playlist.id,
                              index,
                              tracks.length - 1,
                              adjustNewIndex: false,
                            );
                      },
                    ),
                  ListTile(
                    leading: const Icon(
                      Icons.edit_outlined,
                      color: OxColors.textPrimary,
                    ),
                    title: const Text(
                      'Edit Song Info',
                      style: TextStyle(color: OxColors.textPrimary),
                    ),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      showEditSongDialog(context, ref, song);
                    },
                  ),
                  ListTile(
                    leading: const Icon(
                      Icons.playlist_remove_rounded,
                      color: OxColors.textSecondary,
                    ),
                    title: const Text(
                      'Remove from Playlist',
                      style: TextStyle(color: OxColors.textPrimary),
                    ),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      await ref
                          .read(playlistDaoProvider)
                          .removeSongAt(playlist.id, index);
                    },
                  ),
                  ListTile(
                    leading: const Icon(
                      Icons.delete_outline_rounded,
                      color: OxColors.accent,
                    ),
                    title: const Text(
                      'Delete from Ox Library',
                      style: TextStyle(color: OxColors.accent),
                    ),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      await showDeleteSongsDialog(context, ref, [song]);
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

  Future<void> _showSortSheet(
    BuildContext context,
    Playlist playlist,
    Map<String, Song> songsById,
  ) async {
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
                    'Sort Playlist Order',
                    style: TextStyle(
                      color: OxColors.textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                for (final opt in SongSortOption.values)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    title: Text(
                      opt.label,
                      style: const TextStyle(color: OxColors.textPrimary),
                    ),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      await ref
                          .read(playlistDaoProvider)
                          .sortPlaylist(playlist.id, opt, songsById);
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _duplicatePlaylist(
    BuildContext context,
    Playlist playlist,
  ) async {
    final name = await showOxTextPromptDialog(
      context,
      title: 'Duplicate Playlist',
      hintText: 'New playlist name',
      confirmLabel: 'Duplicate',
      initialText: '${playlist.name} Copy',
    );
    if (name != null && name.isNotEmpty) {
      await ref.read(playlistDaoProvider).duplicatePlaylist(playlist.id, name);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Created "$name"')),
        );
      }
    }
  }

  Future<void> _renamePlaylist(BuildContext context, Playlist playlist) async {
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

  Future<void> _pickCustomCover(BuildContext context, Playlist playlist) async {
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
        p.join(
          coverDir.path,
          'pl_${playlist.id}_${DateTime.now().millisecondsSinceEpoch}.jpg',
        ),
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

  Future<void> _deletePlaylist(BuildContext context, Playlist playlist) async {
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

  static String _formatTotalDuration(Duration d) {
    final hours = d.inHours;
    final mins = d.inMinutes.remainder(60);
    if (hours > 0) return '${hours}h ${mins}m';
    if (mins > 0) return '$mins min';
    return '${d.inSeconds}s';
  }
}

class _PlaylistSelectionDock extends StatelessWidget {
  const _PlaylistSelectionDock({
    required this.selectedCount,
    required this.onPlayNext,
    required this.onAddToQueue,
    required this.onAddToPlaylist,
    required this.onRemoveFromPlaylist,
    required this.onDeleteFromLibrary,
  });

  final int selectedCount;
  final VoidCallback? onPlayNext;
  final VoidCallback? onAddToQueue;
  final VoidCallback? onAddToPlaylist;
  final VoidCallback? onRemoveFromPlaylist;
  final VoidCallback? onDeleteFromLibrary;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: OxColors.surface,
        border: Border(top: BorderSide(color: OxColors.borderSubtle)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _PlaylistDockBtn(
                icon: Icons.queue_play_next_rounded,
                label: 'Play Next',
                onTap: onPlayNext,
              ),
              _PlaylistDockBtn(
                icon: Icons.add_to_queue_rounded,
                label: 'Queue',
                onTap: onAddToQueue,
              ),
              _PlaylistDockBtn(
                icon: Icons.playlist_add_rounded,
                label: 'Playlist',
                onTap: onAddToPlaylist,
              ),
              _PlaylistDockBtn(
                key: const ValueKey('playlist_bulk_remove_btn'),
                icon: Icons.playlist_remove_rounded,
                label: 'Remove',
                onTap: onRemoveFromPlaylist,
              ),
              _PlaylistDockBtn(
                key: const ValueKey('playlist_bulk_delete_btn'),
                icon: Icons.delete_outline_rounded,
                label: 'Delete',
                color: OxColors.accent,
                onTap: onDeleteFromLibrary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlaylistDockBtn extends StatelessWidget {
  const _PlaylistDockBtn({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color = OxColors.textPrimary,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final effectiveColor = onTap == null ? OxColors.textMuted : color;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: effectiveColor, size: 20),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                color: effectiveColor,
                fontSize: 10,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
