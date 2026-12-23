import 'package:flutter/foundation.dart';

/// Lightweight playback event persisted whenever a song is listened to past
/// the threshold (>30%).
@immutable
class PlayHistory {
  const PlayHistory({
    required this.id,
    required this.songId,
    required this.playedAt,
    required this.listenedFraction,
  });

  final int id;
  final String songId;
  final DateTime playedAt;
  final double listenedFraction;
}
