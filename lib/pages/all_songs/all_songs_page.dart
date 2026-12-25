import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/ox_constants.dart';
import '../../core/providers/providers.dart';
import '../../core/theme/ox_theme.dart';
import '../../data/models/song.dart';
import '../../widgets/playlist_picker_sheet.dart';
import '../../widgets/queue_sheet.dart';
import '../../widgets/queueable_song_tile.dart';
import '../../widgets/song_tile.dart';

class AllSongsPage extends ConsumerStatefulWidget {
  const AllSongsPage({
    super.key,
    required this.onOpenPlay,
  });

  final VoidCallback onOpenPlay;

  @override
  ConsumerState<AllSongsPage> createState() => _AllSongsPageState();
}

class _AllSongsPageState extends ConsumerState<AllSongsPage> {
  bool _searchExpanded = false;
  bool _selectionMode = false;
  final Set<String> _selectedIds = <String>{};
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  @override
  void dispose() {
    _searchController.dispose();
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
    ref.read(allSongsMultiSelectActiveProvider.notifier).setActive(active);
  }

  void _toggleSearch() {
    setState(() {
      _searchExpanded = !_searchExpanded;
    });
    if (_searchExpanded) {
      _searchFocus.requestFocus();
    } else {
      _searchController.clear();
      ref.read(songSearchQueryProvider.notifier).clear();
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
    final songs = ref.watch(sortedSongsProvider);
    final sortOption = ref.watch(songSortProvider);
    final searchQuery = ref.watch(songSearchQueryProvider);
    final profile = ref.watch(profileProvider);
    final allSongsShuffle = profile.allSongsShuffle;
    final playback = ref.watch(playbackProvider);
    final activeSong = playback.currentSong;

    final songIdsSet = songs.map((s) => s.id).toSet();
    final activeSelectedIds = _selectedIds.where(songIdsSet.contains).toSet();
    final selectedSongs =
        songs.where((s) => activeSelectedIds.contains(s.id)).toList();
    final allSelected =
        songs.isNotEmpty && activeSelectedIds.length == songs.length;

    final mq = MediaQuery.of(context);

    return SafeArea(
      bottom: false,
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header row: standard mode vs multi-select mode.
              if (_selectionMode)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 16, 12, 8),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Cancel selection',
                        onPressed: () => _setSelectionMode(false),
                        icon: const Icon(
                          Icons.close_rounded,
                          color: OxColors.textPrimary,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          '${selectedSongs.length} selected',
                          style: const TextStyle(
                            color: OxColors.textPrimary,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.4,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: songs.isEmpty
                            ? null
                            : () {
                                setState(() {
                                  if (allSelected) {
                                    _selectedIds.clear();
                                  } else {
                                    _selectedIds
                                      ..clear()
                                      ..addAll(songs.map((s) => s.id));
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
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 10, 8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'All Songs',
                          style: TextStyle(
                            color: OxColors.textPrimary,
                            fontSize: 30,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.9,
                          ),
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('all_songs_queue_btn'),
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
                      IconButton(
                        key: const ValueKey('all_songs_select_toggle'),
                        tooltip: 'Select multiple',
                        onPressed: songs.isEmpty
                            ? null
                            : () => _setSelectionMode(true),
                        icon: const Icon(
                          Icons.checklist_rounded,
                          color: OxColors.textPrimary,
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('all_songs_search_toggle'),
                        onPressed: _toggleSearch,
                        icon: Icon(
                          _searchExpanded
                              ? Icons.close_rounded
                              : Icons.search_rounded,
                          color: _searchExpanded
                              ? OxColors.accent
                              : OxColors.textPrimary,
                        ),
                        tooltip:
                            _searchExpanded ? 'Close search' : 'Search songs',
                      ),
                      IconButton(
                        onPressed: () async {
                          final added = await ref
                              .read(audioQueryServiceProvider)
                              .pickAndImportAudioFiles(ref.read(songDaoProvider));
                          if (added.isNotEmpty && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Added ${added.length} '
                                  '${added.length == 1 ? 'track' : 'tracks'} to library',
                                ),
                              ),
                            );
                          }
                        },
                        icon: const Icon(
                          Icons.add_rounded,
                          color: OxColors.textPrimary,
                        ),
                        tooltip: 'Import audio files',
                      ),
                    ],
                  ),
                ),

              // Expandable live search field.
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: _searchExpanded
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                        child: TextField(
                          key: const ValueKey('all_songs_search_field'),
                          controller: _searchController,
                          focusNode: _searchFocus,
                          style: const TextStyle(color: OxColors.textPrimary),
                          onChanged: (val) => ref
                              .read(songSearchQueryProvider.notifier)
                              .setQuery(val),
                          decoration: InputDecoration(
                            hintText: 'Search title or artist',
                            prefixIcon: const Icon(
                              Icons.search_rounded,
                              color: OxColors.textSecondary,
                              size: 20,
                            ),
                            suffixIcon: searchQuery.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(
                                      Icons.clear_rounded,
                                      size: 18,
                                      color: OxColors.textSecondary,
                                    ),
                                    onPressed: () {
                                      _searchController.clear();
                                      ref
                                          .read(
                                              songSearchQueryProvider.notifier)
                                          .clear();
                                    },
                                  )
                                : null,
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),

              // Play All & Shuffle row + compact count & sort control.
              if (!_selectionMode && songs.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('all_songs_play_all_btn'),
                          onPressed: () async {
                            await ref
                                .read(profileProvider.notifier)
                                .setAllSongsShuffle(false);
                            await ref.read(playerServiceProvider).playSongList(
                                  songs,
                                  initialIndex: 0,
                                  shuffle: false,
                                  contextId: 'all_songs',
                                  contextTitle: 'All Songs',
                                );
                            widget.onOpenPlay();
                          },
                          icon: const Icon(
                            Icons.play_arrow_rounded,
                            color: OxColors.accent,
                            size: 20,
                          ),
                          label: const Text(
                            'Play All',
                            style: TextStyle(color: OxColors.accent),
                          ),
                          style: OutlinedButton.styleFrom(
                            backgroundColor: OxColors.surface,
                            side:
                                const BorderSide(color: OxColors.borderSubtle),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('all_songs_shuffle_btn'),
                          onPressed: () async {
                            final nextShuffle = !allSongsShuffle;
                            await ref
                                .read(profileProvider.notifier)
                                .setAllSongsShuffle(nextShuffle);
                            await ref
                                .read(playerServiceProvider)
                                .toggleOrStartShuffle(
                                  songs,
                                  contextId: 'all_songs',
                                  contextTitle: 'All Songs',
                                );
                          },
                          icon: const Icon(
                            Icons.shuffle_rounded,
                            color: OxColors.textPrimary,
                            size: 18,
                          ),
                          label: const Text(
                            'Shuffle',
                            style: TextStyle(color: OxColors.textPrimary),
                          ),
                          style: OutlinedButton.styleFrom(
                            backgroundColor: allSongsShuffle
                                ? OxColors.accent
                                : OxColors.surface,
                            side: BorderSide(
                              color: allSongsShuffle
                                  ? OxColors.accent
                                  : OxColors.borderSubtle,
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

              // Compact sort control row.
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Row(
                  children: [
                    Text(
                      '${songs.length} ${songs.length == 1 ? 'song' : 'songs'}',
                      style: const TextStyle(
                        color: OxColors.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: OxColors.surface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: OxColors.borderSubtle),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<SongSortOption>(
                          value: sortOption,
                          dropdownColor: OxColors.surfaceElevated,
                          iconEnabledColor: OxColors.accent,
                          isDense: true,
                          style: const TextStyle(
                            color: OxColors.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                          onChanged: (val) {
                            if (val != null) {
                              ref.read(songSortProvider.notifier).setSort(val);
                            }
                          },
                          items: SongSortOption.values
                              .map(
                                (opt) => DropdownMenuItem<SongSortOption>(
                                  value: opt,
                                  child: Text(opt.label),
                                ),
                              )
                              .toList(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Flat vertical song list.
              Expanded(
                child: songs.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 32),
                          child: Text(
                            _searchExpanded && searchQuery.trim().isNotEmpty
                                ? 'No matching tracks'
                                : 'No songs in your library yet.\nDownload from a link or add MP3s from device.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: OxColors.textSecondary,
                              fontSize: 14,
                              height: 1.5,
                            ),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.only(
                          bottom: OxConstants.listBottomClearance,
                        ),
                        itemCount: songs.length,
                        itemBuilder: (context, index) {
                          final song = songs[index];
                          final isSelected = activeSelectedIds.contains(song.id);

                          return QueueableSongTile(
                            swipeKey: ValueKey('all_swipe_${song.id}'),
                            song: song,
                            enabled: !_selectionMode,
                            child: SongTile(
                              song: song,
                              isActive: activeSong?.id == song.id,
                              selectable: _selectionMode,
                              selected: isSelected,
                              onTap: _selectionMode
                                  ? () => _toggleSelectId(song.id)
                                  : () async {
                                      await ref
                                          .read(playerServiceProvider)
                                          .playSongList(
                                            songs,
                                            initialIndex: index,
                                            shuffle: allSongsShuffle,
                                            contextId: 'all_songs',
                                            contextTitle: 'All Songs',
                                          );
                                      widget.onOpenPlay();
                                    },
                              onLongPress: _selectionMode
                                  ? () => _toggleSelectId(song.id)
                                  : () => _showSongActions(context, song, songs, index),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),

          // Multi-select bottom action dock (clears RadialNav bottom hold zone cleanly).
          if (_selectionMode)
            Positioned(
              left: 16,
              right: 16,
              bottom: OxConstants.radialBottomZoneHeight + mq.padding.bottom * 0.5,
              child: _SelectionActionBar(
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
                onDelete: selectedSongs.isEmpty
                    ? null
                    : () async {
                        final deleted = await showDeleteSongsDialog(
                          context,
                          ref,
                          selectedSongs,
                        );
                        if (deleted && mounted) {
                          _setSelectionMode(false);
                        }
                      },
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _showSongActions(
    BuildContext context,
    Song song,
    List<Song> currentList,
    int listIndex,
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
                      await ref.read(playerServiceProvider).playSongList(
                            currentList,
                            initialIndex: listIndex,
                          );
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
                      Icons.playlist_add_rounded,
                      color: OxColors.textPrimary,
                    ),
                    title: const Text(
                      'Add to Playlist',
                      style: TextStyle(color: OxColors.textPrimary),
                    ),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      showAddToPlaylistSheet(context, ref, song);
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
                      Icons.info_outline_rounded,
                      color: OxColors.textPrimary,
                    ),
                    title: const Text(
                      'Song Info',
                      style: TextStyle(color: OxColors.textPrimary),
                    ),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _showSongInfoDialog(context, song);
                    },
                  ),
                  ListTile(
                    leading: const Icon(
                      Icons.delete_outline_rounded,
                      color: OxColors.accent,
                    ),
                    title: const Text(
                      'Remove / Delete Song',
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

  Future<void> _showSongInfoDialog(BuildContext context, Song song) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Text(
            song.title,
            style: const TextStyle(color: OxColors.textPrimary, fontSize: 18),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _InfoRow(label: 'Artist', value: song.artist),
              if (song.album != null && song.album!.isNotEmpty)
                _InfoRow(label: 'Album', value: song.album!),
              _InfoRow(
                label: 'Duration',
                value: song.duration > Duration.zero
                    ? formatDuration(song.duration)
                    : 'Unknown',
              ),
              _InfoRow(label: 'Plays', value: '${song.playCount}'),
              _InfoRow(
                label: 'Added',
                value: song.addedAt.toLocal().toString().split('.').first,
              ),
              _InfoRow(label: 'File', value: song.filePath),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text(
                'Done',
                style: TextStyle(color: OxColors.accent),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SelectionActionBar extends StatelessWidget {
  const _SelectionActionBar({
    required this.selectedCount,
    required this.onPlayNext,
    required this.onAddToQueue,
    required this.onAddToPlaylist,
    required this.onDelete,
  });

  final int selectedCount;
  final VoidCallback? onPlayNext;
  final VoidCallback? onAddToQueue;
  final VoidCallback? onAddToPlaylist;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: OxColors.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: OxColors.border),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _DockButton(
            icon: Icons.queue_play_next_rounded,
            label: 'Play Next',
            onTap: onPlayNext,
          ),
          _DockButton(
            icon: Icons.add_to_queue_rounded,
            label: 'Queue',
            onTap: onAddToQueue,
          ),
          _DockButton(
            key: const ValueKey('all_songs_bulk_add_playlist'),
            icon: Icons.playlist_add_rounded,
            label: 'Playlist',
            onTap: onAddToPlaylist,
          ),
          _DockButton(
            key: const ValueKey('all_songs_bulk_delete'),
            icon: Icons.delete_outline_rounded,
            label: 'Delete',
            color: OxColors.accent,
            onTap: onDelete,
          ),
        ],
      ),
    );
  }
}

class _DockButton extends StatelessWidget {
  const _DockButton({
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
    final disabled = onTap == null;
    final effectiveColor = disabled ? OxColors.textMuted : color;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: effectiveColor, size: 21),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                color: effectiveColor,
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: const TextStyle(
              color: OxColors.textSecondary,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.7,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: const TextStyle(color: OxColors.textPrimary, fontSize: 13.5),
          ),
        ],
      ),
    );
  }
}
