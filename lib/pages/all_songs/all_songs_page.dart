import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/ox_constants.dart';
import '../../core/providers/providers.dart';
import '../../core/theme/ox_theme.dart';
import '../../data/models/song.dart';
import '../../widgets/playlist_picker_sheet.dart';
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
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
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

  @override
  Widget build(BuildContext context) {
    final songs = ref.watch(sortedSongsProvider);
    final sortOption = ref.watch(songSortProvider);
    final searchQuery = ref.watch(songSearchQueryProvider);
    final activeSong = ref.watch(playbackProvider).currentSong;

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 12, 8),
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
                  key: const ValueKey('all_songs_search_toggle'),
                  onPressed: _toggleSearch,
                  icon: Icon(
                    _searchExpanded ? Icons.close_rounded : Icons.search_rounded,
                    color: _searchExpanded
                        ? OxColors.accent
                        : OxColors.textPrimary,
                  ),
                  tooltip: _searchExpanded ? 'Close search' : 'Search songs',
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

          // Expandable live search field (v1 confirmed).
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
                      onChanged: (val) =>
                          ref.read(songSearchQueryProvider.notifier).setQuery(val),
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
                                      .read(songSearchQueryProvider.notifier)
                                      .clear();
                                },
                              )
                            : null,
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),

          // Compact sort control row.
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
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
                      return SongTile(
                        song: song,
                        isActive: activeSong?.id == song.id,
                        onTap: () async {
                          await ref.read(playerServiceProvider).playSongList(
                                songs,
                                initialIndex: index,
                              );
                          widget.onOpenPlay();
                        },
                        onLongPress: () => _showSongActions(context, song),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _showSongActions(BuildContext context, Song song) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 16),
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
                const SizedBox(height: 14),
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
                    'Remove from Library',
                    style: TextStyle(color: OxColors.accent),
                  ),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    await ref.read(songDaoProvider).deleteSong(song.id);
                    await ref
                        .read(playerServiceProvider)
                        .removeSongFromQueue(song.id);
                  },
                ),
              ],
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
