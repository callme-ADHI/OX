import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/theme/ox_theme.dart';
import '../data/models/playlist.dart';
import '../data/models/song.dart';

/// Displays local file artwork, remote thumbnail URL, or Ox's minimal
/// vinyl placeholder on an accent-tinted surface.
class ArtworkView extends StatelessWidget {
  const ArtworkView({
    super.key,
    this.artworkPath,
    this.artworkUrl,
    this.size = 48,
    this.borderRadius = 8,
    this.iconSize = 22,
  });

  final String? artworkPath;
  final String? artworkUrl;
  final double size;
  final double borderRadius;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    Widget child;
    final path = artworkPath;
    final url = artworkUrl;

    if (path != null && path.isNotEmpty && File(path).existsSync()) {
      child = Image.file(
        File(path),
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _PlaceholderArtwork(iconSize: iconSize),
      );
    } else if (url != null && url.isNotEmpty) {
      child = Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _PlaceholderArtwork(iconSize: iconSize),
      );
    } else {
      child = _PlaceholderArtwork(iconSize: iconSize);
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: SizedBox(
        width: size,
        height: size,
        child: child,
      ),
    );
  }
}

class _PlaceholderArtwork extends StatelessWidget {
  const _PlaceholderArtwork({required this.iconSize});
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF1A0B08),
      ),
      child: Center(
        child: Icon(
          Icons.album_outlined,
          size: iconSize,
          color: OxColors.accent.withValues(alpha: 0.85),
        ),
      ),
    );
  }
}

/// Playlist cover widget implementing the confirmed rule:
/// custom image override when present, otherwise an auto 2x2 collage of up to
/// 4 track artworks (or single cover if 1 track, placeholder if empty).
class PlaylistCover extends StatelessWidget {
  const PlaylistCover({
    super.key,
    required this.playlist,
    required this.songsById,
    this.size = 56,
    this.borderRadius = 8,
  });

  final Playlist playlist;
  final Map<String, Song> songsById;
  final double size;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final customPath = playlist.customCoverPath;
    if (customPath != null &&
        customPath.isNotEmpty &&
        File(customPath).existsSync()) {
      return ArtworkView(
        artworkPath: customPath,
        size: size,
        borderRadius: borderRadius,
        iconSize: size * 0.42,
      );
    }

    final trackArts = <String?>[];
    for (final sid in playlist.songIds) {
      final song = songsById[sid];
      if (song != null &&
          song.artworkPath != null &&
          song.artworkPath!.isNotEmpty) {
        if (!trackArts.contains(song.artworkPath)) {
          trackArts.add(song.artworkPath);
        }
      }
      if (trackArts.length >= 4) break;
    }

    if (trackArts.isEmpty) {
      return ArtworkView(
        size: size,
        borderRadius: borderRadius,
        iconSize: size * 0.42,
      );
    }

    if (trackArts.length == 1) {
      return ArtworkView(
        artworkPath: trackArts.first,
        size: size,
        borderRadius: borderRadius,
        iconSize: size * 0.42,
      );
    }

    // 2x2 collage for 2–4 distinct artworks (repeating gracefully up to 4 tiles).
    final tiles = List<String?>.generate(
      4,
      (i) => trackArts[i % trackArts.length],
    );
    final half = size / 2;

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: SizedBox(
        width: size,
        height: size,
        child: Column(
          children: [
            Row(
              children: [
                ArtworkView(
                  artworkPath: tiles[0],
                  size: half,
                  borderRadius: 0,
                  iconSize: half * 0.45,
                ),
                ArtworkView(
                  artworkPath: tiles[1],
                  size: half,
                  borderRadius: 0,
                  iconSize: half * 0.45,
                ),
              ],
            ),
            Row(
              children: [
                ArtworkView(
                  artworkPath: tiles[2],
                  size: half,
                  borderRadius: 0,
                  iconSize: half * 0.45,
                ),
                ArtworkView(
                  artworkPath: tiles[3],
                  size: half,
                  borderRadius: 0,
                  iconSize: half * 0.45,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
