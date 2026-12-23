import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/ox_constants.dart';
import '../../core/providers/providers.dart';
import '../../core/theme/ox_theme.dart';
import '../../data/models/download_task.dart';
import '../../data/models/resolved_link.dart';
import '../../widgets/artwork_view.dart';

class DownloadPage extends ConsumerStatefulWidget {
  const DownloadPage({super.key});

  @override
  ConsumerState<DownloadPage> createState() => _DownloadPageState();
}

class _DownloadPageState extends ConsumerState<DownloadPage> {
  final TextEditingController _urlController = TextEditingController();
  bool _resolving = false;
  ResolvedLink? _resolved;
  final Set<String> _selectedItemIds = <String>{};
  bool _autoCreatePlaylist = true;

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _resolveUrl() async {
    final raw = _urlController.text.trim();
    if (raw.isEmpty) return;

    FocusScope.of(context).unfocus();
    setState(() {
      _resolving = true;
      _resolved = null;
      _selectedItemIds.clear();
    });

    final result = await ref.read(linkResolverProvider).resolve(raw);
    if (!mounted) return;
    setState(() {
      _resolving = false;
      _resolved = result;
      _autoCreatePlaylist = result.type == ResolvedLinkType.playlist;
      if (result.isSupported) {
        _selectedItemIds
          ..clear()
          ..addAll(result.items.map((e) => e.id));
      }
    });
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text != null && text.isNotEmpty) {
      _urlController.text = text;
      setState(() {});
    }
  }

  Future<void> _downloadSelected(ResolvedLink resolved) async {
    final selected = resolved.items
        .where((item) => _selectedItemIds.contains(item.id))
        .toList();
    if (selected.isEmpty) return;

    final playlistName =
        resolved.type == ResolvedLinkType.playlist && _autoCreatePlaylist
            ? (resolved.playlistTitle ?? 'Downloaded Playlist')
            : null;

    await ref.read(downloadServiceProvider).enqueueTracks(
          selected,
          autoCreatePlaylistName: playlistName,
        );

    if (mounted) {
      setState(() {
        _resolved = null;
        _selectedItemIds.clear();
        _urlController.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Queued ${selected.length} '
            '${selected.length == 1 ? 'track' : 'tracks'} for download',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final tasks = ref.watch(downloadTasksProvider).value ?? const <DownloadTask>[];
    final activeTasks = tasks.where((t) => t.status.isActive).toList();
    final historyTasks = tasks.where((t) => t.status.isHistory).toList();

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
            'Download',
            style: TextStyle(
              color: OxColors.textPrimary,
              fontSize: 30,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.9,
            ),
          ),
          const SizedBox(height: 16),

          // URL Input & Resolve trigger.
          TextField(
            key: const ValueKey('download_url_input'),
            controller: _urlController,
            style: const TextStyle(color: OxColors.textPrimary, fontSize: 14),
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.go,
            onSubmitted: (_) => _resolveUrl(),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Paste a YouTube, Spotify, or song link',
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_urlController.text.isNotEmpty)
                    IconButton(
                      icon: const Icon(
                        Icons.clear_rounded,
                        size: 18,
                        color: OxColors.textSecondary,
                      ),
                      onPressed: () {
                        _urlController.clear();
                        setState(() => _resolved = null);
                      },
                    ),
                  IconButton(
                    icon: const Icon(
                      Icons.content_paste_rounded,
                      size: 19,
                      color: OxColors.textSecondary,
                    ),
                    tooltip: 'Paste link',
                    onPressed: _pasteFromClipboard,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              key: const ValueKey('download_resolve_btn'),
              onPressed: _resolving ? null : _resolveUrl,
              child: _resolving
                  ? const SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: OxColors.textPrimary,
                      ),
                    )
                  : const Text('Resolve'),
            ),
          ),

          // Preview card or error after resolving.
          if (_resolved != null) ...[
            const SizedBox(height: 20),
            _buildPreviewSection(_resolved!),
          ],

          // Active downloads.
          if (activeTasks.isNotEmpty) ...[
            const SizedBox(height: 28),
            Text(
              'Active Downloads (${activeTasks.length})',
              style: const TextStyle(
                color: OxColors.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 12),
            ...activeTasks.map(_buildActiveTaskRow),
          ],

          // Download history.
          if (historyTasks.isNotEmpty) ...[
            const SizedBox(height: 28),
            Row(
              children: [
                Text(
                  'History (${historyTasks.length})',
                  style: const TextStyle(
                    color: OxColors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.3,
                  ),
                ),
                const Spacer(),
                if (historyTasks.any((t) => t.status == TaskStatus.failed))
                  TextButton(
                    onPressed: () {
                      ref.read(downloadServiceProvider).retryAllFailed();
                    },
                    child: const Text(
                      'Retry All',
                      style: TextStyle(color: OxColors.accent),
                    ),
                  ),
                TextButton(
                  onPressed: () {
                    ref.read(downloadDaoProvider).clearHistory();
                  },
                  child: const Text(
                    'Clear',
                    style: TextStyle(color: OxColors.textSecondary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ...historyTasks.map(_buildHistoryTaskRow),
          ],
        ],
      ),
    );
  }

  Widget _buildPreviewSection(ResolvedLink resolved) {
    if (!resolved.isSupported) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: OxColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: OxColors.accent.withValues(alpha: 0.45)),
        ),
        child: Row(
          children: [
            const Icon(Icons.error_outline_rounded, color: OxColors.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                resolved.errorMessage ?? 'Source not supported.',
                style: const TextStyle(
                  color: OxColors.textPrimary,
                  fontSize: 13.5,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (resolved.type == ResolvedLinkType.single) {
      final item = resolved.items.first;
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: OxColors.surface,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          children: [
            Row(
              children: [
                ArtworkView(
                  artworkUrl: item.thumbnailUrl,
                  size: 62,
                  borderRadius: 10,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: OxColors.textPrimary,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        [
                          item.artist,
                          if (item.duration != null)
                            formatDuration(item.duration!),
                        ].join(' • '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: OxColors.textSecondary,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => _downloadSelected(resolved),
                icon: const Icon(Icons.download_rounded, size: 19),
                label: const Text('Download'),
              ),
            ),
          ],
        ),
      );
    }

    // Playlist preview with checkboxes + Download All (N) + Auto-create playlist toggle.
    final playlistName = resolved.playlistTitle ?? 'Playlist';
    final selectedCount = _selectedItemIds.length;

    return Material(
      color: OxColors.surface,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      playlistName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: OxColors.textPrimary,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${resolved.items.length} tracks detected',
                      style: const TextStyle(
                        color: OxColors.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: () {
                  setState(() {
                    if (_selectedItemIds.length == resolved.items.length) {
                      _selectedItemIds.clear();
                    } else {
                      _selectedItemIds
                        ..clear()
                        ..addAll(resolved.items.map((e) => e.id));
                    }
                  });
                },
                child: Text(
                  _selectedItemIds.length == resolved.items.length
                      ? 'Deselect All'
                      : 'Select All',
                  style: const TextStyle(color: OxColors.accent, fontSize: 13),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(
              "Also create playlist '$playlistName' in Ox",
              style: const TextStyle(
                color: OxColors.textPrimary,
                fontSize: 13,
              ),
            ),
            value: _autoCreatePlaylist,
            onChanged: (v) => setState(() => _autoCreatePlaylist = v),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: selectedCount == 0
                  ? null
                  : () => _downloadSelected(resolved),
              icon: const Icon(Icons.download_rounded, size: 19),
              label: Text('Download All ($selectedCount)'),
            ),
          ),
          const SizedBox(height: 12),
          const Divider(height: 1),
          const SizedBox(height: 6),
          ...resolved.items.map((item) {
            final checked = _selectedItemIds.contains(item.id);
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Checkbox(
                    value: checked,
                    onChanged: (val) {
                      setState(() {
                        if (val == true) {
                          _selectedItemIds.add(item.id);
                        } else {
                          _selectedItemIds.remove(item.id);
                        }
                      });
                    },
                  ),
                  ArtworkView(
                    artworkUrl: item.thumbnailUrl,
                    size: 40,
                    borderRadius: 6,
                    iconSize: 18,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: OxColors.textPrimary,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          [
                            item.artist,
                            if (item.duration != null)
                              formatDuration(item.duration!),
                          ].join(' • '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: OxColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Download track',
                    onPressed: () async {
                      await ref
                          .read(downloadServiceProvider)
                          .enqueueTracks([item]);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Queued "${item.title}"')),
                        );
                      }
                    },
                    icon: const Icon(
                      Icons.download_for_offline_outlined,
                      color: OxColors.accent,
                      size: 21,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    ),
    );
  }

  Widget _buildActiveTaskRow(DownloadTask task) {
    final pct = (task.progress * 100).round();
    final statusLabel = switch (task.status) {
      TaskStatus.queued => 'Queued',
      TaskStatus.downloading => '$pct%',
      TaskStatus.converting => 'Converting…',
      _ => '',
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: OxColors.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          ArtworkView(
            artworkUrl: task.thumbnailUrl,
            size: 46,
            borderRadius: 8,
            iconSize: 20,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        task.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: OxColors.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      statusLabel,
                      style: const TextStyle(
                        color: OxColors.textSecondary,
                        fontSize: 12,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: task.status == TaskStatus.queued
                        ? null
                        : task.progress.clamp(0.0, 1.0),
                    minHeight: 3,
                    backgroundColor: OxColors.track,
                    valueColor:
                        const AlwaysStoppedAnimation<Color>(OxColors.accent),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Cancel download',
            onPressed: () {
              ref.read(downloadServiceProvider).cancelTask(task.id);
            },
            icon: const Icon(
              Icons.close_rounded,
              color: OxColors.textSecondary,
              size: 20,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHistoryTaskRow(DownloadTask task) {
    final isDone = task.status == TaskStatus.completed;
    final isFailed = task.status == TaskStatus.failed;

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        if (isDone) {
          ref
              .read(pageIndexProvider.notifier)
              .setPage(OxConstants.pageAllSongs);
        } else if (isFailed) {
          _showFailedTaskDialog(task);
        }
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Row(
          children: [
            ArtworkView(
              artworkUrl: task.thumbnailUrl,
              size: 44,
              borderRadius: 8,
              iconSize: 19,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: OxColors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    isDone
                        ? 'Added to All Songs'
                        : (task.errorMessage ?? 'Download failed — tap to retry'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isFailed
                          ? OxColors.accent
                          : OxColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (isDone)
              const Icon(
                Icons.check_circle_outline_rounded,
                color: OxColors.success,
                size: 21,
              )
            else if (isFailed)
              IconButton(
                tooltip: 'Retry download',
                onPressed: () {
                  ref.read(downloadServiceProvider).retryTask(task.id);
                },
                icon: const Icon(
                  Icons.refresh_rounded,
                  color: OxColors.accent,
                  size: 22,
                ),
              )
            else
              const Icon(
                Icons.cancel_outlined,
                color: OxColors.textMuted,
                size: 20,
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showFailedTaskDialog(DownloadTask task) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Text(
            task.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: OxColors.textPrimary, fontSize: 17),
          ),
          content: Text(
            task.errorMessage ?? 'Download failed.',
            style: const TextStyle(
              color: OxColors.textSecondary,
              fontSize: 13.5,
              height: 1.45,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                ref.read(downloadDaoProvider).deleteTask(task.id);
              },
              child: const Text(
                'Remove',
                style: TextStyle(color: OxColors.textSecondary),
              ),
            ),
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                ref.read(downloadServiceProvider).retryTask(task.id);
              },
              child: const Text('Retry'),
            ),
          ],
        );
      },
    );
  }
}
