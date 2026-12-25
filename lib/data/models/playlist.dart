import 'package:flutter/foundation.dart';

/// User-created or download-generated playlist.
@immutable
class Playlist {
  const Playlist({
    required this.id,
    required this.name,
    required this.songIds,
    required this.createdAt,
    this.customCoverPath,
    this.shuffleEnabled = false,
  });

  final String id;
  final String name;
  final List<String> songIds;
  final DateTime createdAt;
  final String? customCoverPath;
  final bool shuffleEnabled;

  Playlist copyWith({
    String? id,
    String? name,
    List<String>? songIds,
    DateTime? createdAt,
    String? customCoverPath,
    bool clearCustomCover = false,
    bool? shuffleEnabled,
  }) {
    return Playlist(
      id: id ?? this.id,
      name: name ?? this.name,
      songIds: songIds ?? this.songIds,
      createdAt: createdAt ?? this.createdAt,
      customCoverPath:
          clearCustomCover ? null : (customCoverPath ?? this.customCoverPath),
      shuffleEnabled: shuffleEnabled ?? this.shuffleEnabled,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Playlist &&
        other.id == id &&
        other.name == name &&
        listEquals(other.songIds, songIds) &&
        other.createdAt == createdAt &&
        other.customCoverPath == customCoverPath &&
        other.shuffleEnabled == shuffleEnabled;
  }

  @override
  int get hashCode => Object.hash(
        id,
        name,
        Object.hashAll(songIds),
        createdAt,
        customCoverPath,
        shuffleEnabled,
      );
}
