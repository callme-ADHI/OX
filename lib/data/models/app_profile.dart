import 'package:flutter/foundation.dart';

enum OxNavStyle {
  normal('normal', 'Normal Bar'),
  radial('radial', 'Radial Gesture');

  const OxNavStyle(this.storageKey, this.label);
  final String storageKey;
  final String label;

  static OxNavStyle fromStorage(String? raw) {
    return OxNavStyle.values.firstWhere(
      (v) => v.storageKey == raw,
      orElse: () => OxNavStyle.normal,
    );
  }
}

/// Persisted user preferences and last-stopped playback state.
@immutable
class AppProfile {
  const AppProfile({
    this.hapticsEnabled = true,
    this.radialSoundEnabled = true,
    this.navStyle = OxNavStyle.normal,
    this.allSongsShuffle = false,
    this.lastPlayedSongId,
    this.lastPlayedPosition = Duration.zero,
    this.lastContextId,
    this.lastContextTitle,
    this.lastQueueJson,
  });

  final bool hapticsEnabled;
  final bool radialSoundEnabled;
  final OxNavStyle navStyle;
  final bool allSongsShuffle;
  final String? lastPlayedSongId;
  final Duration lastPlayedPosition;
  final String? lastContextId;
  final String? lastContextTitle;
  final String? lastQueueJson;

  AppProfile copyWith({
    bool? hapticsEnabled,
    bool? radialSoundEnabled,
    OxNavStyle? navStyle,
    bool? allSongsShuffle,
    String? lastPlayedSongId,
    bool clearLastPlayedSong = false,
    Duration? lastPlayedPosition,
    String? lastContextId,
    String? lastContextTitle,
    String? lastQueueJson,
  }) {
    return AppProfile(
      hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
      radialSoundEnabled: radialSoundEnabled ?? this.radialSoundEnabled,
      navStyle: navStyle ?? this.navStyle,
      allSongsShuffle: allSongsShuffle ?? this.allSongsShuffle,
      lastPlayedSongId: clearLastPlayedSong
          ? null
          : (lastPlayedSongId ?? this.lastPlayedSongId),
      lastPlayedPosition: lastPlayedPosition ?? this.lastPlayedPosition,
      lastContextId: lastContextId ?? this.lastContextId,
      lastContextTitle: lastContextTitle ?? this.lastContextTitle,
      lastQueueJson: lastQueueJson ?? this.lastQueueJson,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AppProfile &&
        other.hapticsEnabled == hapticsEnabled &&
        other.radialSoundEnabled == radialSoundEnabled &&
        other.navStyle == navStyle &&
        other.allSongsShuffle == allSongsShuffle &&
        other.lastPlayedSongId == lastPlayedSongId &&
        other.lastPlayedPosition == lastPlayedPosition &&
        other.lastContextId == lastContextId &&
        other.lastContextTitle == lastContextTitle &&
        other.lastQueueJson == lastQueueJson;
  }

  @override
  int get hashCode => Object.hash(
        hapticsEnabled,
        radialSoundEnabled,
        navStyle,
        allSongsShuffle,
        lastPlayedSongId,
        lastPlayedPosition,
        lastContextId,
        lastContextTitle,
        lastQueueJson,
      );
}
