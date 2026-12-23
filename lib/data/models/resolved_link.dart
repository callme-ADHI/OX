import 'package:flutter/foundation.dart';

enum ResolvedLinkType { single, playlist, unsupported }

enum LinkSource { youtube, spotify, direct, generic }

@immutable
class ResolvedTrackMeta {
  const ResolvedTrackMeta({
    required this.id,
    required this.sourceUrl,
    required this.title,
    required this.artist,
    required this.source,
    this.duration,
    this.thumbnailUrl,
    this.videoId,
    this.streamUrl,
    this.contentLength,
  });

  final String id;
  final String sourceUrl;
  final String title;
  final String artist;
  final LinkSource source;
  final Duration? duration;
  final String? thumbnailUrl;
  final String? videoId;
  final String? streamUrl;
  final int? contentLength;
}

@immutable
class ResolvedLink {
  const ResolvedLink({
    required this.type,
    required this.source,
    required this.originalUrl,
    this.playlistTitle,
    this.items = const [],
    this.errorMessage,
  });

  const ResolvedLink.unsupported({
    required String originalUrl,
    required String message,
    LinkSource source = LinkSource.generic,
  }) : this(
          type: ResolvedLinkType.unsupported,
          source: source,
          originalUrl: originalUrl,
          errorMessage: message,
        );

  final ResolvedLinkType type;
  final LinkSource source;
  final String originalUrl;
  final String? playlistTitle;
  final List<ResolvedTrackMeta> items;
  final String? errorMessage;

  bool get isSupported =>
      type != ResolvedLinkType.unsupported && items.isNotEmpty;
}
