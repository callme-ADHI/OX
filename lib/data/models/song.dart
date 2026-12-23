import 'package:flutter/foundation.dart';

/// Core domain model representing a track in the Ox local library
/// or a scanned track from device storage.
@immutable
class Song {
  const Song({
    required this.id,
    required this.filePath,
    required this.title,
    required this.artist,
    required this.duration,
    this.artworkPath,
    this.album,
    this.sourceUrl,
    this.deviceAudioId,
    required this.addedAt,
    this.playCount = 0,
    this.lastPlayedAt,
  });

  final String id;
  final String filePath;
  final String title;
  final String artist;
  final Duration duration;
  final String? artworkPath;
  final String? album;
  final String? sourceUrl;
  final int? deviceAudioId;
  final DateTime addedAt;
  final int playCount;
  final DateTime? lastPlayedAt;

  Song copyWith({
    String? id,
    String? filePath,
    String? title,
    String? artist,
    Duration? duration,
    String? artworkPath,
    bool clearArtworkPath = false,
    String? album,
    String? sourceUrl,
    int? deviceAudioId,
    DateTime? addedAt,
    int? playCount,
    DateTime? lastPlayedAt,
  }) {
    return Song(
      id: id ?? this.id,
      filePath: filePath ?? this.filePath,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      duration: duration ?? this.duration,
      artworkPath: clearArtworkPath ? null : (artworkPath ?? this.artworkPath),
      album: album ?? this.album,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      deviceAudioId: deviceAudioId ?? this.deviceAudioId,
      addedAt: addedAt ?? this.addedAt,
      playCount: playCount ?? this.playCount,
      lastPlayedAt: lastPlayedAt ?? this.lastPlayedAt,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Song &&
        other.id == id &&
        other.filePath == filePath &&
        other.title == title &&
        other.artist == artist &&
        other.duration == duration &&
        other.artworkPath == artworkPath &&
        other.album == album &&
        other.sourceUrl == sourceUrl &&
        other.deviceAudioId == deviceAudioId &&
        other.addedAt == addedAt &&
        other.playCount == playCount &&
        other.lastPlayedAt == lastPlayedAt;
  }

  @override
  int get hashCode => Object.hash(
        id,
        filePath,
        title,
        artist,
        duration,
        artworkPath,
        album,
        sourceUrl,
        deviceAudioId,
        addedAt,
        playCount,
        lastPlayedAt,
      );
}

enum SongSortOption {
  titleAsc('Title (A–Z)'),
  recentlyAdded('Recently Added'),
  duration('Duration');

  const SongSortOption(this.label);
  final String label;
}
