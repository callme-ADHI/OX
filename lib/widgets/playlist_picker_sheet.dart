import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers/providers.dart';
import '../core/theme/ox_theme.dart';
import '../data/models/song.dart';
import 'artwork_view.dart';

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
  await ref.read(playlistDaoProvider).createPlaylist(
        result,
        initialSongIds: initialSongId != null ? [initialSongId] : const [],
      );
  return result;
}

/// Shared bottom sheet for adding a song to an existing or newly created playlist.
Future<void> showAddToPlaylistSheet(
  BuildContext context,
  WidgetRef ref,
  Song song,
) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) {
      return Consumer(
        builder: (context, sheetRef, _) {
          final playlists = sheetRef.watch(playlistsProvider).value ?? const [];
          final songs = sheetRef.watch(allSongsProvider).value ?? const [];
          final songsById = {for (final s in songs) s.id: s};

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
                      'Add to Playlist',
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
                        initialSongId: song.id,
                      );
                      if (created != null && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Added "${song.title}" to $created'),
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
                        final alreadyIn = playlist.songIds.contains(song.id);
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
                          trailing: alreadyIn
                              ? const Icon(
                                  Icons.check_rounded,
                                  color: OxColors.accent,
                                  size: 20,
                                )
                              : null,
                          onTap: () async {
                            final added = await ref
                                .read(playlistDaoProvider)
                                .addSongToPlaylist(playlist.id, song.id);
                            if (ctx.mounted) Navigator.of(ctx).pop();
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    added
                                        ? 'Added to "${playlist.name}"'
                                        : 'Already in "${playlist.name}"',
                                  ),
                                ),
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
