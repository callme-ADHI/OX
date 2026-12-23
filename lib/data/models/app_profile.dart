import 'package:flutter/foundation.dart';

/// Persisted user preferences and last-stopped playback state.
@immutable
class AppProfile {
  const AppProfile({
    this.hapticsEnabled = true,
    this.radialSoundEnabled = true,
    this.lastPlayedSongId,
    this.lastPlayedPosition = Duration.zero,
  });

  final bool hapticsEnabled;
  final bool radialSoundEnabled;
  final String? lastPlayedSongId;
  final Duration lastPlayedPosition;

  AppProfile copyWith({
    bool? hapticsEnabled,
    bool? radialSoundEnabled,
    String? lastPlayedSongId,
    bool clearLastPlayedSong = false,
    Duration? lastPlayedPosition,
  }) {
    return AppProfile(
      hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
      radialSoundEnabled: radialSoundEnabled ?? this.radialSoundEnabled,
      lastPlayedSongId: clearLastPlayedSong
          ? null
          : (lastPlayedSongId ?? this.lastPlayedSongId),
      lastPlayedPosition: lastPlayedPosition ?? this.lastPlayedPosition,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AppProfile &&
        other.hapticsEnabled == hapticsEnabled &&
        other.radialSoundEnabled == radialSoundEnabled &&
        other.lastPlayedSongId == lastPlayedSongId &&
        other.lastPlayedPosition == lastPlayedPosition;
  }

  @override
  int get hashCode => Object.hash(
        hapticsEnabled,
        radialSoundEnabled,
        lastPlayedSongId,
        lastPlayedPosition,
      );
}
