import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/ox_constants.dart';
import '../../core/providers/providers.dart';
import '../../core/theme/ox_theme.dart';
import '../../data/models/song.dart';
import '../../data/services/audio_query_service.dart';
import '../../widgets/queueable_song_tile.dart';
import '../../widgets/song_tile.dart';

class AllMp3Page extends ConsumerStatefulWidget {
  const AllMp3Page({
    super.key,
    required this.onOpenPlay,
  });

  final VoidCallback onOpenPlay;

  @override
  ConsumerState<AllMp3Page> createState() => _AllMp3PageState();
}

class _AllMp3PageState extends ConsumerState<AllMp3Page> {
  final Set<int> _importingIds = <int>{};
  bool _importingAll = false;

  Future<void> _addToLibrary(DeviceAudioSong item) async {
    if (_importingIds.contains(item.deviceId)) return;
    setState(() => _importingIds.add(item.deviceId));
    try {
      await ref.read(audioQueryServiceProvider).importDeviceSong(
            item,
            ref.read(songDaoProvider),
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Added "${item.song.title}" to All Songs')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _importingIds.remove(item.deviceId));
      }
    }
  }

  Future<void> _importAllUnadded(List<DeviceAudioSong> unadded) async {
    if (_importingAll || unadded.isEmpty) return;
    setState(() => _importingAll = true);
    var added = 0;
    try {
      final service = ref.read(audioQueryServiceProvider);
      final dao = ref.read(songDaoProvider);
      for (final item in unadded) {
        if (!mounted) break;
        if (_importingIds.contains(item.deviceId)) continue;
        setState(() => _importingIds.add(item.deviceId));
        try {
          await service.importDeviceSong(item, dao);
          added++;
        } finally {
          if (mounted) {
            setState(() => _importingIds.remove(item.deviceId));
          }
        }
      }
      if (mounted && added > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Added $added ${added == 1 ? 'track' : 'tracks'} to All Songs',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _importingAll = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final deviceSongsAsync = ref.watch(deviceSongsProvider);
    final librarySongs = ref.watch(allSongsProvider).value ?? const <Song>[];
    final activeSong = ref.watch(playbackProvider).currentSong;

    final addedDeviceIds = librarySongs
        .map((s) => s.deviceAudioId)
        .whereType<int>()
        .toSet();
    final addedPaths = librarySongs.map((s) => s.filePath).toSet();

    final deviceList = deviceSongsAsync.value ?? const <DeviceAudioSong>[];
    final unaddedItems = deviceList
        .where(
          (item) =>
              !addedDeviceIds.contains(item.deviceId) &&
              !addedPaths.contains(item.song.filePath),
        )
        .toList();

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 12, 10),
            child: Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'All MP3',
                        style: TextStyle(
                          color: OxColors.textPrimary,
                          fontSize: 30,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.9,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'On-device audio scan',
                        style: TextStyle(
                          color: OxColors.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                if (unaddedItems.isNotEmpty)
                  TextButton.icon(
                    key: const ValueKey('all_mp3_import_all_btn'),
                    onPressed: _importingAll
                        ? null
                        : () => _importAllUnadded(unaddedItems),
                    icon: const Icon(
                      Icons.playlist_add_check_rounded,
                      color: OxColors.accent,
                      size: 18,
                    ),
                    label: Text(
                      _importingAll
                          ? 'Adding…'
                          : 'Add All (${unaddedItems.length})',
                      style: const TextStyle(
                        color: OxColors.accent,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                IconButton(
                  tooltip: 'Rescan device',
                  onPressed: () {
                    ref
                        .read(deviceSongsProvider.notifier)
                        .refresh(requestPermission: true);
                  },
                  icon: const Icon(
                    Icons.refresh_rounded,
                    color: OxColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: deviceSongsAsync.when(
              loading: () => const Center(
                child: CircularProgressIndicator(color: OxColors.accent),
              ),
              error: (err, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Could not scan device audio: $err',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: OxColors.textSecondary),
                      ),
                      const SizedBox(height: 14),
                      FilledButton(
                        onPressed: () {
                          ref
                              .read(deviceSongsProvider.notifier)
                              .refresh(requestPermission: true);
                        },
                        child: const Text('Retry Scan'),
                      ),
                    ],
                  ),
                ),
              ),
              data: (deviceSongs) {
                if (deviceSongs.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.folder_open_rounded,
                            size: 42,
                            color: OxColors.textSecondary,
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            'No MP3 files found or audio permission not granted yet.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: OxColors.textSecondary,
                              fontSize: 14,
                              height: 1.45,
                            ),
                          ),
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: () {
                              ref
                                  .read(deviceSongsProvider.notifier)
                                  .refresh(requestPermission: true);
                            },
                            child: const Text('Scan Device Audio'),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return RefreshIndicator(
                  color: OxColors.accent,
                  backgroundColor: OxColors.surface,
                  onRefresh: () => ref
                      .read(deviceSongsProvider.notifier)
                      .refresh(requestPermission: true),
                  child: ListView.builder(
                    padding: const EdgeInsets.only(
                      bottom: OxConstants.listBottomClearance,
                    ),
                    itemCount: deviceSongs.length,
                    itemBuilder: (context, index) {
                      final item = deviceSongs[index];
                      final isAdded = addedDeviceIds.contains(item.deviceId) ||
                          addedPaths.contains(item.song.filePath);
                      final isImporting =
                          _importingIds.contains(item.deviceId);
                      final isActive =
                          activeSong?.filePath == item.song.filePath;

                      return QueueableSongTile(
                        swipeKey: ValueKey('mp3_swipe_${item.deviceId}'),
                        song: item.song,
                        child: SongTile(
                          song: item.song,
                          isActive: isActive,
                          onTap: () async {
                            await ref
                                .read(playerServiceProvider)
                                .playSingleSong(item.song);
                            widget.onOpenPlay();
                          },
                          trailing: isImporting
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: OxColors.accent,
                                  ),
                                )
                              : isAdded
                                  ? const Padding(
                                      padding: EdgeInsets.all(6),
                                      child: Icon(
                                        Icons.check_circle_rounded,
                                        color: OxColors.accent,
                                        size: 24,
                                      ),
                                    )
                                  : IconButton(
                                      key: ValueKey(
                                        'all_mp3_add_${item.deviceId}',
                                      ),
                                      tooltip: 'Add to All Songs',
                                      onPressed: () => _addToLibrary(item),
                                      icon: const Icon(
                                        Icons.add_circle_outline_rounded,
                                        color: OxColors.accent,
                                        size: 24,
                                      ),
                                    ),
                        ),
                      );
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
}
