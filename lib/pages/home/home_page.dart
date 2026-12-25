import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/ox_constants.dart';
import '../../core/providers/providers.dart';
import '../../core/theme/ox_theme.dart';
import '../../data/models/playlist.dart';
import '../../data/models/song.dart';
import '../../widgets/artwork_view.dart';
import '../../widgets/playlist_picker_sheet.dart';
import '../../widgets/queue_sheet.dart';
import '../playlists/playlist_detail_page.dart';

class HomePage extends ConsumerWidget {
  const HomePage({
    super.key,
    required this.onOpenPlay,
  });

  final VoidCallback onOpenPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playback = ref.watch(playbackProvider);
    final profile = ref.watch(profileProvider);
    final freqSongsAsync = ref.watch(frequentlyPlayedProvider);
    final freqSongs = freqSongsAsync.value ?? const <Song>[];
    final allSongs = ref.watch(allSongsProvider).value ?? const <Song>[];
    final songsById = {for (final s in allSongs) s.id: s};
    final playlists = ref.watch(playlistsProvider).value ?? const <Playlist>[];
    final currentSong = playback.currentSong;

    return SafeArea(
      bottom: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          20,
          24,
          20,
          OxConstants.listBottomClearance,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Ox',
                    style: TextStyle(
                      color: OxColors.textPrimary,
                      fontSize: 34,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -1.2,
                    ),
                  ),
                ),
                if (allSongs.isNotEmpty)
                  IconButton(
                    key: const ValueKey('home_shuffle_library_btn'),
                    tooltip: profile.allSongsShuffle
                        ? 'Shuffle On (tap for normal order)'
                        : 'Shuffle Library',
                    onPressed: () async {
                      await ref
                          .read(profileProvider.notifier)
                          .setAllSongsShuffle(!profile.allSongsShuffle);
                      await ref
                          .read(playerServiceProvider)
                          .toggleOrStartShuffle(
                            allSongs,
                            contextId: 'all_songs',
                            contextTitle: 'All Songs',
                          );
                    },
                    icon: Icon(
                      Icons.shuffle_rounded,
                      color: profile.allSongsShuffle
                          ? OxColors.accent
                          : OxColors.textPrimary,
                      size: 22,
                    ),
                  ),
                IconButton(
                  key: const ValueKey('home_queue_btn'),
                  tooltip: 'Queue',
                  onPressed: () => showQueueSheet(context, ref),
                  icon: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      const Icon(
                        Icons.queue_music_rounded,
                        color: OxColors.textSecondary,
                        size: 23,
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
            const SizedBox(height: 24),

            // Block 1: Now Playing / Last Stopped card.
            _NowPlayingCard(
              song: currentSong,
              isPlaying: playback.isPlaying,
              progress: playback.progress,
              contextTitle: playback.contextTitle,
              onTap: currentSong == null ? null : onOpenPlay,
            ),

            const SizedBox(height: 36),

            // Block 2: Frequently Played horizontal row.
            const Text(
              'Frequently Played',
              style: TextStyle(
                color: OxColors.textPrimary,
                fontSize: 19,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.4,
              ),
            ),
            const SizedBox(height: 16),
            if (freqSongs.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Tracks you play regularly will appear here.',
                  style: TextStyle(
                    color: OxColors.textSecondary,
                    fontSize: 13.5,
                  ),
                ),
              )
            else
              SizedBox(
                height: 184,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: freqSongs.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 14),
                  itemBuilder: (context, index) {
                    final song = freqSongs[index];
                    return GestureDetector(
                      onTap: () async {
                        await ref.read(playerServiceProvider).playSongList(
                              freqSongs,
                              initialIndex: index,
                            );
                        onOpenPlay();
                      },
                      onLongPress: () => _showQuickSongSheet(context, ref, song),
                      child: SizedBox(
                        width: 138,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ArtworkView(
                              artworkPath: song.artworkPath,
                              size: 138,
                              borderRadius: 10,
                              iconSize: 42,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              song.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: OxColors.textPrimary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                                letterSpacing: -0.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),

            if (playlists.isNotEmpty) ...[
              const SizedBox(height: 32),
              const Text(
                'Playlists',
                style: TextStyle(
                  color: OxColors.textPrimary,
                  fontSize: 19,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                height: 184,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: playlists.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 14),
                  itemBuilder: (context, index) {
                    final pl = playlists[index];
                    return GestureDetector(
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => PlaylistDetailPage(
                              playlistId: pl.id,
                              onOpenPlay: onOpenPlay,
                            ),
                          ),
                        );
                      },
                      child: SizedBox(
                        width: 138,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            PlaylistCover(
                              playlist: pl,
                              songsById: songsById,
                              size: 138,
                              borderRadius: 10,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              pl.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: OxColors.textPrimary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                                letterSpacing: -0.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _showQuickSongSheet(
    BuildContext context,
    WidgetRef ref,
    Song song,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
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
              const SizedBox(height: 12),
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
                  await ref.read(playerServiceProvider).enqueueNext([song]);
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
                  await ref.read(playerServiceProvider).enqueueLast([song]);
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
            ],
          ),
        ),
      ),
    );
  }
}

class _NowPlayingCard extends StatelessWidget {
  const _NowPlayingCard({
    required this.song,
    required this.isPlaying,
    required this.progress,
    this.contextTitle,
    required this.onTap,
  });

  final Song? song;
  final bool isPlaying;
  final double progress;
  final String? contextTitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    if (song == null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: OxColors.surface,
          borderRadius: BorderRadius.circular(18),
        ),
        child: const Row(
          children: [
            ArtworkView(
              size: 64,
              borderRadius: 10,
              iconSize: 28,
            ),
            SizedBox(width: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Nothing played yet',
                    style: TextStyle(
                      color: OxColors.textPrimary,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.3,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Hold the bottom bar to browse songs or downloads.',
                    style: TextStyle(
                      color: OxColors.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Material(
      color: OxColors.surface,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  ArtworkView(
                    artworkPath: song!.artworkPath,
                    size: 76,
                    borderRadius: 12,
                    iconSize: 32,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: isPlaying
                                    ? OxColors.accent
                                    : OxColors.textSecondary,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '${isPlaying ? 'NOW PLAYING' : 'LAST STOPPED'}'
                                '${(contextTitle != null && contextTitle!.isNotEmpty) ? ' · ${contextTitle!.toUpperCase()}' : ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: isPlaying
                                      ? OxColors.accent
                                      : OxColors.textSecondary,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.0,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          song!.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: OxColors.textPrimary,
                            fontSize: 19,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.4,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          song!.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: OxColors.textSecondary,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: OxColors.textSecondary,
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 3,
              child: LinearProgressIndicator(
                value: progress,
                backgroundColor: OxColors.track,
                valueColor:
                    const AlwaysStoppedAnimation<Color>(OxColors.accent),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
