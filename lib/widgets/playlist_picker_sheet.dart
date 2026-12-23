import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/providers/providers.dart';
import '../core/theme/ox_theme.dart';
import '../data/models/playlist.dart';
import '../data/models/song.dart';
import 'artwork_view.dart';
import 'song_tile.dart';

/// Reusable modal text-input dialog whose controller lifecycle is bound to the
/// dialog widget itself (disposed only after exit transitions complete).
Future<String?> showOxTextPromptDialog(
  BuildContext context, {
  required String title,
  required String hintText,
  required String confirmLabel,
  String initialText = '',
  Key? fieldKey,
}) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => _OxTextPromptDialog(
      title: title,
      hintText: hintText,
      confirmLabel: confirmLabel,
      initialText: initialText,
      fieldKey: fieldKey,
    ),
  );
}

class _OxTextPromptDialog extends StatefulWidget {
  const _OxTextPromptDialog({
    required this.title,
    required this.hintText,
    required this.confirmLabel,
    required this.initialText,
    this.fieldKey,
  });

  final String title;
  final String hintText;
  final String confirmLabel;
  final String initialText;
  final Key? fieldKey;

  @override
  State<_OxTextPromptDialog> createState() => _OxTextPromptDialogState();
}

class _OxTextPromptDialogState extends State<_OxTextPromptDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.title,
        style: const TextStyle(color: OxColors.textPrimary, fontSize: 18),
      ),
      content: TextField(
        key: widget.fieldKey,
        controller: _controller,
        autofocus: true,
        style: const TextStyle(color: OxColors.textPrimary),
        decoration: InputDecoration(hintText: widget.hintText),
        textInputAction: TextInputAction.done,
        onSubmitted: (val) => Navigator.of(context).pop(val.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(
            'Cancel',
            style: TextStyle(color: OxColors.textSecondary),
          ),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

/// Prompts the user to create a new playlist and returns its name, or null.
Future<String?> showCreatePlaylistDialog(
  BuildContext context,
  WidgetRef ref, {
  String? initialTitle,
  String? initialSongId,
  List<String> initialSongIds = const [],
}) async {
  final result = await showOxTextPromptDialog(
    context,
    title: 'New Playlist',
    hintText: 'Playlist name',
    confirmLabel: 'Create',
    initialText: initialTitle ?? '',
    fieldKey: const ValueKey('playlist_name_input'),
  );

  if (result == null || result.isEmpty) return null;
  final mergedIds = [
    ...initialSongIds,
    if (initialSongId != null && initialSongId.isNotEmpty) initialSongId,
  ];
  await ref.read(playlistDaoProvider).createPlaylist(
        result,
        initialSongIds: mergedIds,
      );
  return result;
}

/// Shared bottom sheet for adding a single song to an existing or new playlist.
Future<void> showAddToPlaylistSheet(
  BuildContext context,
  WidgetRef ref,
  Song song,
) async {
  await showAddMultipleToPlaylistSheet(context, ref, [song]);
}

/// Shared bottom sheet for adding one or many selected songs to a playlist.
Future<void> showAddMultipleToPlaylistSheet(
  BuildContext context,
  WidgetRef ref,
  List<Song> selectedSongs,
) async {
  if (selectedSongs.isEmpty) return;
  final targetIds = selectedSongs.map((s) => s.id).toList();

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) {
      return Consumer(
        builder: (context, sheetRef, _) {
          final playlists = sheetRef.watch(playlistsProvider).value ?? const [];
          final allSongs = sheetRef.watch(allSongsProvider).value ?? const [];
          final songsById = {for (final s in allSongs) s.id: s};

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 20),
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
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Text(
                      selectedSongs.length == 1
                          ? 'Add to Playlist'
                          : 'Add ${selectedSongs.length} Songs to Playlist',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    leading: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: OxColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.add_rounded,
                        color: OxColors.accent,
                      ),
                    ),
                    title: const Text(
                      'New Playlist',
                      style: TextStyle(
                        color: OxColors.textPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      final created = await showCreatePlaylistDialog(
                        context,
                        ref,
                        initialSongIds: targetIds,
                      );
                      if (created != null && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              selectedSongs.length == 1
                                  ? 'Added "${selectedSongs.first.title}" to $created'
                                  : 'Added ${selectedSongs.length} tracks to $created',
                            ),
                          ),
                        );
                      }
                    },
                  ),
                  if (playlists.isNotEmpty) const Divider(height: 1),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 320),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: playlists.length,
                      itemBuilder: (context, index) {
                        final playlist = playlists[index];
                        final alreadyCount = targetIds
                            .where((id) => playlist.songIds.contains(id))
                            .length;
                        final allAlreadyIn = alreadyCount == targetIds.length;
                        return ListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 20),
                          leading: PlaylistCover(
                            playlist: playlist,
                            songsById: songsById,
                            size: 48,
                          ),
                          title: Text(
                            playlist.name,
                            style: const TextStyle(color: OxColors.textPrimary),
                          ),
                          subtitle: Text(
                            '${playlist.songIds.length} '
                            '${playlist.songIds.length == 1 ? 'song' : 'songs'}',
                            style:
                                const TextStyle(color: OxColors.textSecondary),
                          ),
                          trailing: allAlreadyIn
                              ? const Icon(
                                  Icons.check_rounded,
                                  color: OxColors.accent,
                                  size: 20,
                                )
                              : (alreadyCount > 0
                                  ? Text(
                                      '$alreadyCount/${targetIds.length}',
                                      style: const TextStyle(
                                        color: OxColors.textSecondary,
                                        fontSize: 12,
                                      ),
                                    )
                                  : null),
                          onTap: () async {
                            final addedCount = await ref
                                .read(playlistDaoProvider)
                                .addSongsToPlaylist(playlist.id, targetIds);
                            if (ctx.mounted) Navigator.of(ctx).pop();
                            if (context.mounted) {
                              final msg = addedCount == 0
                                  ? (targetIds.length == 1
                                      ? 'Already in "${playlist.name}"'
                                      : 'All selected songs are already in "${playlist.name}"')
                                  : (targetIds.length == 1
                                      ? 'Added to "${playlist.name}"'
                                      : 'Added $addedCount ${addedCount == 1 ? 'song' : 'songs'} to "${playlist.name}"');
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(msg)),
                              );
                            }
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

/// Modal picker allowing a playlist owner to multi-select tracks from All Songs
/// and batch-insert them into [playlist].
Future<void> showAddSongsFromLibrarySheet(
  BuildContext context,
  WidgetRef ref,
  Playlist playlist,
) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _AddSongsFromLibrarySheet(playlistId: playlist.id),
  );
}

class _AddSongsFromLibrarySheet extends ConsumerStatefulWidget {
  const _AddSongsFromLibrarySheet({required this.playlistId});

  final String playlistId;

  @override
  ConsumerState<_AddSongsFromLibrarySheet> createState() =>
      _AddSongsFromLibrarySheetState();
}

class _AddSongsFromLibrarySheetState
    extends ConsumerState<_AddSongsFromLibrarySheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  final Set<String> _pickedIds = <String>{};
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final playlists = ref.watch(playlistsProvider).value ?? const <Playlist>[];
    final playlist = playlists.cast<Playlist?>().firstWhere(
          (pl) => pl?.id == widget.playlistId,
          orElse: () => null,
        );
    final existingIds = (playlist?.songIds ?? const <String>[]).toSet();

    final allSongs = ref.watch(allSongsProvider).value ?? const <Song>[];
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? allSongs
        : allSongs
            .where(
              (s) =>
                  s.title.toLowerCase().contains(q) ||
                  s.artist.toLowerCase().contains(q),
            )
            .toList();
    final availableFiltered =
        filtered.where((s) => !existingIds.contains(s.id)).toList();

    final sheetHeight = MediaQuery.sizeOf(context).height * 0.84;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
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
                      child: Text(
                        'Add Songs',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    if (availableFiltered.isNotEmpty)
                      TextButton(
                        onPressed: () {
                          setState(() {
                            final allPicked = availableFiltered
                                .every((s) => _pickedIds.contains(s.id));
                            if (allPicked) {
                              for (final s in availableFiltered) {
                                _pickedIds.remove(s.id);
                              }
                            } else {
                              for (final s in availableFiltered) {
                                _pickedIds.add(s.id);
                              }
                            }
                          });
                        },
                        child: Text(
                          availableFiltered
                                  .every((s) => _pickedIds.contains(s.id))
                              ? 'Clear'
                              : 'Select All',
                          style: const TextStyle(color: OxColors.accent),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
                child: TextField(
                  controller: _searchCtrl,
                  style: const TextStyle(color: OxColors.textPrimary),
                  onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    hintText: 'Search your library',
                    prefixIcon: const Icon(
                      Icons.search_rounded,
                      color: OxColors.textSecondary,
                      size: 20,
                    ),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            icon: const Icon(
                              Icons.clear_rounded,
                              size: 18,
                              color: OxColors.textSecondary,
                            ),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _query = '');
                            },
                          )
                        : null,
                  ),
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: filtered.isEmpty
                    ? Center(
                        child: Text(
                          allSongs.isEmpty
                              ? 'No songs in library yet.'
                              : 'No matching tracks',
                          style: const TextStyle(color: OxColors.textSecondary),
                        ),
                      )
                    : ListView.builder(
                        itemCount: filtered.length,
                        itemBuilder: (context, index) {
                          final song = filtered[index];
                          final inPlaylist = existingIds.contains(song.id);
                          final checked = inPlaylist || _pickedIds.contains(song.id);

                          return Opacity(
                            opacity: inPlaylist ? 0.52 : 1.0,
                            child: SongTile(
                              song: song,
                              selectable: true,
                              selected: checked,
                              trailing: inPlaylist
                                  ? const Text(
                                      'Added',
                                      style: TextStyle(
                                        color: OxColors.textSecondary,
                                        fontSize: 12,
                                      ),
                                    )
                                  : null,
                              onTap: inPlaylist
                                  ? null
                                  : () {
                                      setState(() {
                                        if (_pickedIds.contains(song.id)) {
                                          _pickedIds.remove(song.id);
                                        } else {
                                          _pickedIds.add(song.id);
                                        }
                                      });
                                    },
                            ),
                          );
                        },
                      ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _pickedIds.isEmpty
                        ? null
                        : () async {
                            final orderedIds = allSongs
                                .where((s) => _pickedIds.contains(s.id))
                                .map((s) => s.id)
                                .toList();
                            final addedCount = await ref
                                .read(playlistDaoProvider)
                                .addSongsToPlaylist(widget.playlistId, orderedIds);
                            if (context.mounted) {
                              Navigator.of(context).pop();
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Added $addedCount ${addedCount == 1 ? 'song' : 'songs'} to playlist',
                                  ),
                                ),
                              );
                            }
                          },
                    child: Text(
                      _pickedIds.isEmpty
                          ? 'Select songs to add'
                          : 'Add (${_pickedIds.length}) '
                              '${_pickedIds.length == 1 ? 'Song' : 'Songs'}',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Prompts the user to confirm deleting one or many songs from Ox's library,
/// with optional deletion of Ox-managed audio files inside `ox_audio`.
Future<bool> showDeleteSongsDialog(
  BuildContext context,
  WidgetRef ref,
  List<Song> songs,
) async {
  if (songs.isEmpty) return false;
  final hasManagedFiles = songs.any(
    (s) => p.split(s.filePath).contains('ox_audio'),
  );
  var deleteManagedFiles = hasManagedFiles;

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: Text(
              songs.length == 1
                  ? 'Delete "${songs.first.title}"?'
                  : 'Delete ${songs.length} songs?',
              style: const TextStyle(color: OxColors.textPrimary, fontSize: 18),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  songs.length == 1
                      ? 'Remove this song from Ox library and playlists.'
                      : 'Remove these ${songs.length} songs from Ox library and playlists.',
                  style: const TextStyle(
                    color: OxColors.textSecondary,
                    fontSize: 13.5,
                  ),
                ),
                if (hasManagedFiles) ...[
                  const SizedBox(height: 12),
                  InkWell(
                    onTap: () => setDialogState(
                      () => deleteManagedFiles = !deleteManagedFiles,
                    ),
                    borderRadius: BorderRadius.circular(8),
                    child: Row(
                      children: [
                        Checkbox(
                          value: deleteManagedFiles,
                          onChanged: (v) => setDialogState(
                            () => deleteManagedFiles = v ?? false,
                          ),
                        ),
                        const Expanded(
                          child: Text(
                            'Also delete downloaded/imported files from Ox storage',
                            style: TextStyle(
                              color: OxColors.textPrimary,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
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
          );
        },
      );
    },
  );

  if (confirmed != true) return false;
  final ids = songs.map((s) => s.id).toList();
  await ref.read(songDaoProvider).deleteSongs(
        ids,
        deleteManagedFiles: deleteManagedFiles,
      );
  await ref.read(playerServiceProvider).removeSongsFromQueue(ids.toSet());
  return true;
}

/// Modal dialog to edit a track's Title / Artist / Album cleanly in DB & queue.
Future<void> showEditSongDialog(
  BuildContext context,
  WidgetRef ref,
  Song song,
) async {
  final edited = await showDialog<({String title, String artist, String album})>(
    context: context,
    builder: (ctx) => _EditSongDialog(song: song),
  );
  if (edited == null) return;
  final updated = await ref.read(songDaoProvider).updateSongMetadata(
        song.id,
        title: edited.title,
        artist: edited.artist,
        album: edited.album,
      );
  if (updated != null) {
    ref.read(playerServiceProvider).updateSongInQueue(updated);
  }
}

class _EditSongDialog extends StatefulWidget {
  const _EditSongDialog({required this.song});

  final Song song;

  @override
  State<_EditSongDialog> createState() => _EditSongDialogState();
}

class _EditSongDialogState extends State<_EditSongDialog> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _artistCtrl;
  late final TextEditingController _albumCtrl;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.song.title);
    _artistCtrl = TextEditingController(text: widget.song.artist);
    _albumCtrl = TextEditingController(text: widget.song.album ?? '');
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _artistCtrl.dispose();
    _albumCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text(
        'Edit Song Info',
        style: TextStyle(color: OxColors.textPrimary, fontSize: 18),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _titleCtrl,
            style: const TextStyle(color: OxColors.textPrimary),
            decoration: const InputDecoration(labelText: 'Title'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _artistCtrl,
            style: const TextStyle(color: OxColors.textPrimary),
            decoration: const InputDecoration(labelText: 'Artist'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _albumCtrl,
            style: const TextStyle(color: OxColors.textPrimary),
            decoration: const InputDecoration(labelText: 'Album (optional)'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(
            'Cancel',
            style: TextStyle(color: OxColors.textSecondary),
          ),
        ),
        FilledButton(
          onPressed: () {
            final t = _titleCtrl.text.trim();
            if (t.isEmpty) return;
            Navigator.of(context).pop((
              title: t,
              artist: _artistCtrl.text.trim(),
              album: _albumCtrl.text.trim(),
            ));
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
