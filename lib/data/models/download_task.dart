import 'package:flutter/foundation.dart';

enum TaskStatus {
  queued,
  downloading,
  converting,
  completed,
  failed,
  cancelled;

  bool get isActive =>
      this == TaskStatus.queued ||
      this == TaskStatus.downloading ||
      this == TaskStatus.converting;

  bool get isHistory =>
      this == TaskStatus.completed ||
      this == TaskStatus.failed ||
      this == TaskStatus.cancelled;
}

@immutable
class DownloadTask {
  const DownloadTask({
    required this.id,
    required this.sourceUrl,
    required this.title,
    required this.status,
    this.progress = 0.0,
    this.errorMessage,
    this.thumbnailUrl,
    this.artist,
    this.duration,
    this.songId,
    required this.createdAt,
  });

  final String id;
  final String sourceUrl;
  final String title;
  final TaskStatus status;
  final double progress;
  final String? errorMessage;
  final String? thumbnailUrl;
  final String? artist;
  final Duration? duration;
  final String? songId;
  final DateTime createdAt;

  DownloadTask copyWith({
    String? id,
    String? sourceUrl,
    String? title,
    TaskStatus? status,
    double? progress,
    String? errorMessage,
    bool clearError = false,
    String? thumbnailUrl,
    String? artist,
    Duration? duration,
    String? songId,
    DateTime? createdAt,
  }) {
    return DownloadTask(
      id: id ?? this.id,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      title: title ?? this.title,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      artist: artist ?? this.artist,
      duration: duration ?? this.duration,
      songId: songId ?? this.songId,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DownloadTask &&
        other.id == id &&
        other.sourceUrl == sourceUrl &&
        other.title == title &&
        other.status == status &&
        other.progress == progress &&
        other.errorMessage == errorMessage &&
        other.thumbnailUrl == thumbnailUrl &&
        other.artist == artist &&
        other.duration == duration &&
        other.songId == songId &&
        other.createdAt == createdAt;
  }

  @override
  int get hashCode => Object.hash(
        id,
        sourceUrl,
        title,
        status,
        progress,
        errorMessage,
        thumbnailUrl,
        artist,
        duration,
        songId,
        createdAt,
      );
}
