import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/resolved_link.dart';
import 'audio_query_service.dart';
import 'youtube_extractor.dart';

const _uuid = Uuid();

/// Classifies any pasted URL and resolves track or playlist metadata on-device.
class LinkResolver {
  LinkResolver({
    Dio? dio,
    YoutubeExplode Function()? youtubeFactory,
  })  : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 25),
                followRedirects: true,
                maxRedirects: 5,
                headers: const {
                  'User-Agent':
                      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/126.0.0.0 Mobile Safari/537.36',
                  'Accept': '*/*',
                },
              ),
            ),
        _youtubeFactory = youtubeFactory ?? YoutubeExplode.new;

  final Dio _dio;
  final YoutubeExplode Function() _youtubeFactory;

  static const Set<String> _directAudioExtensions = {
    '.mp3',
    '.m4a',
    '.wav',
    '.flac',
    '.aac',
    '.ogg',
    '.opus',
  };

  static const Set<String> _directVideoExtensions = {
    '.mp4',
    '.m4v',
    '.mov',
    '.webm',
    '.mkv',
    '.m3u8',
  };

  static const Set<String> _directMediaExtensions = {
    ..._directAudioExtensions,
    ..._directVideoExtensions,
  };

  static const Set<String> _youtubeHosts = {
    'youtube.com',
    'www.youtube.com',
    'm.youtube.com',
    'music.youtube.com',
    'youtu.be',
    'youtube-nocookie.com',
    'www.youtube-nocookie.com',
  };

  static const Set<String> _spotifyHosts = {
    'open.spotify.com',
    'play.spotify.com',
    'spotify.com',
    'www.spotify.com',
  };

  static const Set<String> _spotifyShortHosts = {
    'spotify.link',
    'spoti.fi',
  };

  /// Normalizes pasted text or share-sheet snippets into a clean http/https URI.
  static Uri? normalizeUri(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return null;

    // Support `spotify:track:<id>`, `spotify:album:<id>`, `spotify:playlist:<id>`.
    final spotifyUriMatch = RegExp(
      r'^spotify:(track|album|playlist):([A-Za-z0-9]+)$',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (spotifyUriMatch != null) {
      return Uri.https(
        'open.spotify.com',
        '/${spotifyUriMatch.group(1)!.toLowerCase()}/${spotifyUriMatch.group(2)!}',
      );
    }

    String? candidate;
    final urlMatch = RegExp(
      r'''https?://[^\s<>"{}|\\^\[\]`]+''',
      caseSensitive: false,
    ).firstMatch(trimmed);

    if (urlMatch != null) {
      candidate = urlMatch.group(0);
    } else if (!trimmed.contains(RegExp(r'\s'))) {
      candidate = 'https://$trimmed';
    } else {
      final hostMatch = RegExp(
        r'''(?:[a-zA-Z0-9-]+\.)+[a-zA-Z]{2,}(?:/[^\s<>"{}|\\^\[\]`]*)?''',
      ).firstMatch(trimmed);
      if (hostMatch != null) {
        candidate = 'https://${hostMatch.group(0)}';
      }
    }

    if (candidate == null) return null;
    candidate = candidate.replaceFirst(RegExp(r'''[.,;:!?)\]}>"']+$'''), '');

    final uri = Uri.tryParse(candidate);
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty) {
      return null;
    }
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      return null;
    }
    final host = uri.host.toLowerCase();
    final isHostValid = host == 'localhost' ||
        host.contains('.') ||
        RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(host);
    if (!isHostValid) return null;

    return _rewriteCloudShareUri(uri);
  }

  static Uri _rewriteCloudShareUri(Uri uri) {
    final host = uri.host.toLowerCase();
    // Convert Dropbox share preview links (`?dl=0`) into direct file downloads.
    if (host == 'dropbox.com' || host.endsWith('.dropbox.com')) {
      final params = Map<String, String>.from(uri.queryParameters);
      if (params['dl'] != '1' && !params.containsKey('raw')) {
        params['dl'] = '1';
        return uri.replace(queryParameters: params);
      }
      return uri;
    }

    // Convert Google Drive `/file/d/<id>/view` into `/uc?export=download&id=<id>`.
    if (host == 'drive.google.com') {
      final match =
          RegExp(r'^/file/d/([a-zA-Z0-9_-]{10,})(?:/.*)?$').firstMatch(uri.path);
      if (match != null) {
        return Uri.https('drive.google.com', '/uc', {
          'export': 'download',
          'id': match.group(1)!,
        });
      }
    }

    return uri;
  }

  /// Extracts a 11-character YouTube video ID from standard watch, youtu.be,
  /// shorts (even with `?si=` tracking query), live, and embed URLs.
  static String? extractYouTubeVideoId(Uri uri) {
    final vParam = uri.queryParameters['v'];
    if (vParam != null && VideoId.validateVideoId(vParam)) {
      return vParam;
    }

    final host = uri.host.toLowerCase();
    final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (host == 'youtu.be' && segs.isNotEmpty) {
      final candidate = segs.first;
      if (VideoId.validateVideoId(candidate)) return candidate;
    }

    for (var i = 0; i < segs.length - 1; i++) {
      if (segs[i] == 'shorts' || segs[i] == 'live' || segs[i] == 'embed') {
        final candidate = segs[i + 1];
        if (VideoId.validateVideoId(candidate)) return candidate;
      }
    }

    return VideoId.parseVideoId(uri.toString());
  }

  /// Extracts `{kind: 'track'|'playlist'|'album', id: '...'}` from a Spotify URL.
  static ({String kind, String id})? extractSpotifyResource(Uri uri) {
    final host = uri.host.toLowerCase();
    if (!_spotifyHosts.contains(host)) return null;

    var segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segs.isNotEmpty && segs.first.toLowerCase().startsWith('intl-')) {
      segs = segs.sublist(1);
    }
    if (segs.isNotEmpty && segs.first.toLowerCase() == 'embed') {
      segs = segs.sublist(1);
    }
    if (segs.length < 2) return null;

    final kind = segs[0].toLowerCase();
    final id = segs[1];
    if ((kind == 'track' || kind == 'playlist' || kind == 'album') &&
        RegExp(r'^[A-Za-z0-9]+$').hasMatch(id)) {
      return (kind: kind, id: id);
    }
    return null;
  }

  /// Synchronous classification used for pattern-matching routing & unit tests.
  static ({LinkSource source, bool isPlaylist}) classifyUri(Uri uri) {
    final host = uri.host.toLowerCase();
    if (_youtubeHosts.contains(host) || host.endsWith('.youtube.com')) {
      final listId = uri.queryParameters['list']?.trim();
      final isPlaylistPath = uri.pathSegments.contains('playlist');
      final hasVideoId = extractYouTubeVideoId(uri) != null;
      // Treat `list=RD...` algorithmic radio mixes paired with `v=` as single video.
      final isRadioMix =
          listId != null && listId.startsWith('RD') && hasVideoId;
      final isPlaylist =
          !isRadioMix && ((listId != null && listId.isNotEmpty) || isPlaylistPath);
      return (source: LinkSource.youtube, isPlaylist: isPlaylist);
    }

    if (_spotifyHosts.contains(host) || _spotifyShortHosts.contains(host)) {
      final res = extractSpotifyResource(uri);
      final isPlaylist =
          res != null && (res.kind == 'playlist' || res.kind == 'album');
      return (source: LinkSource.spotify, isPlaylist: isPlaylist);
    }

    final ext = p.extension(uri.path).toLowerCase();
    if (_directMediaExtensions.contains(ext)) {
      return (source: LinkSource.direct, isPlaylist: false);
    }

    return (source: LinkSource.generic, isPlaylist: false);
  }

  Future<ResolvedLink> resolve(String rawInput) async {
    final uri = normalizeUri(rawInput);
    if (uri == null) {
      return ResolvedLink.unsupported(
        originalUrl: rawInput,
        message: 'Please enter a valid http/https URL.',
      );
    }

    final classification = classifyUri(uri);
    switch (classification.source) {
      case LinkSource.youtube:
        return _resolveYouTube(uri, isPlaylist: classification.isPlaylist);
      case LinkSource.spotify:
        return _resolveSpotify(uri);
      case LinkSource.direct:
        return _resolveDirect(uri);
      case LinkSource.generic:
        return _resolveGeneric(uri);
    }
  }

  Future<ResolvedLink> _resolveSpotify(Uri initialUri) async {
    try {
      var uri = initialUri;
      final initialHost = uri.host.toLowerCase();
      if (_spotifyShortHosts.contains(initialHost)) {
        final redirectResp = await _dio.getUri<ResponseBody>(
          uri,
          options: Options(
            responseType: ResponseType.stream,
            validateStatus: (s) => s != null && s < 400,
          ),
        );
        _discardStream(redirectResp);
        uri = redirectResp.realUri;
      }

      final resource = extractSpotifyResource(uri);
      if (resource == null) {
        return ResolvedLink.unsupported(
          originalUrl: initialUri.toString(),
          source: LinkSource.spotify,
          message: 'Only Spotify track, album, and playlist links are supported.',
        );
      }

      final canonicalUrl =
          'https://open.spotify.com/${resource.kind}/${resource.id}';
      final embedUrl =
          'https://open.spotify.com/embed/${resource.kind}/${resource.id}';

      final embedData = await _fetchSpotifyEmbedData(embedUrl);
      final entity = embedData.entity;

      if (resource.kind == 'track') {
        String? title =
            (entity?['title'] ?? entity?['name'])?.toString().trim();
        String? artist = _extractSpotifyEntityArtists(entity);
        int? durationMs = (entity?['duration'] as num?)?.toInt();
        String? thumbUrl = _extractSpotifyCoverUrl(entity);

        if (title == null || title.isEmpty || thumbUrl == null) {
          final oembed = await _fetchSpotifyOembed(canonicalUrl);
          if (oembed != null) {
            if (title == null || title.isEmpty) {
              title = oembed['title']?.toString().trim();
            }
            thumbUrl ??= oembed['thumbnail_url']?.toString().trim();
          }
        }

        if (title == null || title.isEmpty) {
          return ResolvedLink.unsupported(
            originalUrl: initialUri.toString(),
            source: LinkSource.spotify,
            message: 'Could not read metadata for this Spotify track.',
          );
        }

        return ResolvedLink(
          type: ResolvedLinkType.single,
          source: LinkSource.spotify,
          originalUrl: initialUri.toString(),
          items: [
            ResolvedTrackMeta(
              id: resource.id,
              sourceUrl: canonicalUrl,
              title: title,
              artist: (artist != null && artist.isNotEmpty)
                  ? artist
                  : 'Spotify Artist',
              source: LinkSource.spotify,
              duration: durationMs != null && durationMs > 0
                  ? Duration(milliseconds: durationMs)
                  : null,
              thumbnailUrl: thumbUrl,
            ),
          ],
        );
      }

      // Playlist or Album
      if (entity == null) {
        return ResolvedLink.unsupported(
          originalUrl: initialUri.toString(),
          source: LinkSource.spotify,
          message:
              'Could not load tracks from this Spotify ${resource.kind}. Make sure it is public.',
        );
      }

      final collectionTitle =
          (entity['title'] ?? entity['name'])?.toString().trim() ??
              'Spotify ${resource.kind == 'album' ? 'Album' : 'Playlist'}';
      final fallbackArtist = _cleanSpotifyText(
        entity['subtitle']?.toString() ?? '',
      );
      final coverUrl = _extractSpotifyCoverUrl(entity);

      final items = <ResolvedTrackMeta>[];
      // Embed payloads cap playlist trackList at 100 entries. When an anonymous
      // accessToken is embedded, paginate Spotify Pathfinder to fetch ALL tracks
      // (including per-track artwork).
      if (resource.kind == 'playlist' && embedData.accessToken != null) {
        final fullPlaylistTracks = await _fetchAllSpotifyPlaylistTracks(
          playlistId: resource.id,
          accessToken: embedData.accessToken!,
          fallbackCoverUrl: coverUrl,
        );
        items.addAll(fullPlaylistTracks);
      }

      if (items.isEmpty) {
        final rawTracks = entity['trackList'];
        if (rawTracks is List) {
          for (final entry in rawTracks) {
            if (entry is! Map) continue;
            final rawTitle = _cleanSpotifyText(entry['title']?.toString() ?? '');
            if (rawTitle.isEmpty) continue;

            final rawUri = entry['uri']?.toString() ?? '';
            String trackId = _uuid.v4();
            String trackUrl = canonicalUrl;
            final trackMatch =
                RegExp(r'^spotify:track:([A-Za-z0-9]+)$').firstMatch(rawUri);
            if (trackMatch != null) {
              trackId = trackMatch.group(1)!;
              trackUrl = 'https://open.spotify.com/track/$trackId';
            }

            final entryArtist =
                _cleanSpotifyText(entry['subtitle']?.toString() ?? '');
            final durMs = (entry['duration'] as num?)?.toInt();

            items.add(
              ResolvedTrackMeta(
                id: trackId,
                sourceUrl: trackUrl,
                title: rawTitle,
                artist: entryArtist.isNotEmpty
                    ? entryArtist
                    : (fallbackArtist.isNotEmpty
                        ? fallbackArtist
                        : 'Spotify Artist'),
                source: LinkSource.spotify,
                duration: durMs != null && durMs > 0
                    ? Duration(milliseconds: durMs)
                    : null,
                thumbnailUrl: coverUrl,
              ),
            );
          }
        }
      }

      if (items.isEmpty) {
        return ResolvedLink.unsupported(
          originalUrl: initialUri.toString(),
          source: LinkSource.spotify,
          message: 'No tracks found inside this Spotify ${resource.kind}.',
        );
      }

      return ResolvedLink(
        type: ResolvedLinkType.playlist,
        source: LinkSource.spotify,
        originalUrl: initialUri.toString(),
        playlistTitle: collectionTitle,
        items: items,
      );
    } catch (e) {
      return ResolvedLink.unsupported(
        originalUrl: initialUri.toString(),
        source: LinkSource.spotify,
        message: 'Spotify lookup failed: $e',
      );
    }
  }

  Future<({Map<String, dynamic>? entity, String? accessToken})>
      _fetchSpotifyEmbedData(String embedUrl) async {
    try {
      final resp = await _dio.get<String>(
        embedUrl,
        options: Options(
          responseType: ResponseType.plain,
          headers: const {
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
            'Accept': 'text/html,application/xhtml+xml,*/*',
          },
          validateStatus: (s) => s == 200,
        ),
      );
      final html = resp.data;
      if (html == null || html.isEmpty) {
        return (entity: null, accessToken: null);
      }
      final doc = html_parser.parse(html);
      final nextScript = doc.querySelector('script#__NEXT_DATA__')?.text;
      if (nextScript != null && nextScript.trim().isNotEmpty) {
        final decoded = jsonDecode(nextScript);
        if (decoded is Map<String, dynamic>) {
          final state = decoded['props']?['pageProps']?['state'];
          final entity = state?['data']?['entity'];
          final token =
              state?['settings']?['session']?['accessToken']?.toString();
          return (
            entity: entity is Map<String, dynamic> ? entity : null,
            accessToken: (token != null && token.isNotEmpty) ? token : null,
          );
        }
      }
      final stateScript = doc.querySelector('script#initial-state')?.text;
      if (stateScript != null && stateScript.trim().isNotEmpty) {
        final decoded = jsonDecode(utf8.decode(base64Decode(stateScript.trim())));
        if (decoded is Map<String, dynamic>) {
          final entity = decoded['data']?['entity'];
          return (
            entity: entity is Map<String, dynamic> ? entity : null,
            accessToken: null,
          );
        }
      }
    } catch (_) {
      // Allow oEmbed fallback.
    }
    return (entity: null, accessToken: null);
  }

  Future<List<ResolvedTrackMeta>> _fetchAllSpotifyPlaylistTracks({
    required String playlistId,
    required String accessToken,
    String? fallbackCoverUrl,
    int maxTracks = 1000,
  }) async {
    const pageLimit = 100;
    const hash =
        '7982b11e21535cd2594badc40030b745671b61a1fa66766e569d45e6364f3422';
    final items = <ResolvedTrackMeta>[];
    var offset = 0;

    try {
      while (items.length < maxTracks) {
        final resp = await _dio.post<dynamic>(
          'https://api-partner.spotify.com/pathfinder/v1/query',
          data: {
            'variables': {
              'uri': 'spotify:playlist:$playlistId',
              'offset': offset,
              'limit': pageLimit,
            },
            'operationName': 'fetchPlaylistContents',
            'extensions': {
              'persistedQuery': {
                'version': 1,
                'sha256Hash': hash,
              },
            },
          },
          options: Options(
            sendTimeout: const Duration(seconds: 6),
            receiveTimeout: const Duration(seconds: 8),
            headers: {
              'Authorization': 'Bearer $accessToken',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'Origin': 'https://open.spotify.com',
              'Referer': 'https://open.spotify.com/',
              'app-platform': 'WebPlayer',
              'User-Agent':
                  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
            },
            validateStatus: (s) => s == 200,
          ),
        );

        final map = resp.data is Map<String, dynamic>
            ? resp.data as Map<String, dynamic>
            : jsonDecode(resp.data.toString()) as Map<String, dynamic>;
        final content = map['data']?['playlistV2']?['content'];
        if (content is! Map) break;

        final totalCount = (content['totalCount'] as num?)?.toInt() ?? 0;
        final rawItems = content['items'];
        if (rawItems is! List || rawItems.isEmpty) break;

        for (final entry in rawItems) {
          if (entry is! Map) continue;
          final trackData = entry['itemV2']?['data'];
          if (trackData is! Map) continue;
          if (trackData['__typename']?.toString() != 'Track') continue;

          final trackTitle =
              _cleanSpotifyText(trackData['name']?.toString() ?? '');
          if (trackTitle.isEmpty) continue;

          final trackUri = trackData['uri']?.toString() ?? '';
          final idMatch =
              RegExp(r'^spotify:track:([A-Za-z0-9]+)$').firstMatch(trackUri);
          final trackId = idMatch?.group(1) ?? _uuid.v4();
          final trackUrl = idMatch != null
              ? 'https://open.spotify.com/track/$trackId'
              : 'https://open.spotify.com/playlist/$playlistId';

          final artistItems = trackData['artists']?['items'];
          final artistNames = <String>[];
          if (artistItems is List) {
            for (final a in artistItems.whereType<Map>()) {
              final name =
                  _cleanSpotifyText(a['profile']?['name']?.toString() ?? '');
              if (name.isNotEmpty) artistNames.add(name);
            }
          }

          final durMs =
              (trackData['trackDuration']?['totalMilliseconds'] as num?)
                  ?.toInt();

          String? trackCover = fallbackCoverUrl;
          final sources = trackData['albumOfTrack']?['coverArt']?['sources'];
          if (sources is List && sources.isNotEmpty) {
            String? bestUrl;
            var bestWidth = -1;
            for (final s in sources.whereType<Map>()) {
              final u = s['url']?.toString();
              final w = (s['width'] as num?)?.toInt() ?? 0;
              if (u != null && u.isNotEmpty && w >= bestWidth) {
                bestWidth = w;
                bestUrl = u;
              }
            }
            if (bestUrl != null) trackCover = bestUrl;
          }

          items.add(
            ResolvedTrackMeta(
              id: trackId,
              sourceUrl: trackUrl,
              title: trackTitle,
              artist: artistNames.isNotEmpty
                  ? artistNames.join(', ')
                  : 'Spotify Artist',
              source: LinkSource.spotify,
              duration:
                  durMs != null && durMs > 0 ? Duration(milliseconds: durMs) : null,
              thumbnailUrl: trackCover,
            ),
          );
          if (items.length >= maxTracks) break;
        }

        offset += rawItems.length;
        if (offset >= totalCount || rawItems.length < pageLimit) break;
      }
    } catch (_) {
      // Partial or empty Pathfinder result falls back to embed trackList if needed.
    }
    return items;
  }

  Future<Map<String, dynamic>?> _fetchSpotifyOembed(String spotifyUrl) async {
    try {
      final oembedUri = Uri.https(
        'open.spotify.com',
        '/oembed',
        {'url': spotifyUrl},
      );
      final resp = await _dio.getUri<dynamic>(
        oembedUri,
        options: Options(validateStatus: (s) => s == 200),
      );
      if (resp.data is Map<String, dynamic>) {
        return resp.data as Map<String, dynamic>;
      }
      if (resp.data is String) {
        final parsed = jsonDecode(resp.data as String);
        if (parsed is Map<String, dynamic>) return parsed;
      }
    } catch (_) {
      // Ignore oEmbed failure.
    }
    return null;
  }

  static String? _extractSpotifyEntityArtists(Map<String, dynamic>? entity) {
    if (entity == null) return null;
    final artistsRaw = entity['artists'];
    if (artistsRaw is List) {
      final names = artistsRaw
          .whereType<Map>()
          .map((a) => _cleanSpotifyText(a['name']?.toString() ?? ''))
          .where((n) => n.isNotEmpty)
          .toList();
      if (names.isNotEmpty) return names.join(', ');
    }
    final sub = _cleanSpotifyText(entity['subtitle']?.toString() ?? '');
    return sub.isNotEmpty ? sub : null;
  }

  static String? _extractSpotifyCoverUrl(Map<String, dynamic>? entity) {
    if (entity == null) return null;
    final coverSources = entity['coverArt']?['sources'];
    if (coverSources is List && coverSources.isNotEmpty) {
      for (final s in coverSources.whereType<Map>()) {
        final url = s['url']?.toString();
        if (url != null && url.isNotEmpty) return url;
      }
    }
    final visualImages = entity['visualIdentity']?['image'];
    if (visualImages is List && visualImages.isNotEmpty) {
      String? bestUrl;
      var bestWidth = -1;
      for (final img in visualImages.whereType<Map>()) {
        final url = img['url']?.toString();
        final width = (img['maxWidth'] as num?)?.toInt() ?? 0;
        if (url != null && url.isNotEmpty && width >= bestWidth) {
          bestWidth = width;
          bestUrl = url;
        }
      }
      if (bestUrl != null) return bestUrl;
    }
    return null;
  }

  static String _cleanSpotifyText(String raw) =>
      raw.replaceAll('\u00a0', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  Future<ResolvedLink> _resolveYouTube(
    Uri uri, {
    required bool isPlaylist,
  }) async {
    YoutubeExplode? yt;
    try {
      yt = _youtubeFactory();
    } catch (_) {
      yt = null;
    }

    try {
      final fallbackVideoId = extractYouTubeVideoId(uri);

      if (isPlaylist) {
        final listParam = uri.queryParameters['list'];
        if (listParam != null && listParam.isNotEmpty) {
          String playlistTitle = 'YouTube Playlist';
          if (yt != null) {
            try {
              final playlist = await yt.playlists
                  .get(listParam)
                  .timeout(const Duration(seconds: 12));
              if (playlist.title.trim().isNotEmpty) {
                playlistTitle = playlist.title.trim();
              }
            } catch (_) {
              // Keep default title; playlist items may still load below.
            }

            try {
              final videos = await yt.playlists
                  .getVideos(listParam)
                  .take(500)
                  .toList()
                  .timeout(const Duration(seconds: 35));
              if (videos.isNotEmpty) {
                final items = videos
                    .map(
                      (v) => _videoToMeta(
                        videoId: v.id.value,
                        sourceUrl: v.url,
                        rawTitle: v.title,
                        author: v.author,
                        duration: v.duration,
                        thumbnailUrl: v.thumbnails.highResUrl,
                      ),
                    )
                    .toList();
                return ResolvedLink(
                  type: ResolvedLinkType.playlist,
                  source: LinkSource.youtube,
                  originalUrl: uri.toString(),
                  playlistTitle: playlistTitle,
                  items: items,
                );
              }
            } catch (_) {
              // Fall through to Innertube JSON playlist lookup below.
            }
          }

          final innertubePlaylist = await _resolveYouTubePlaylistInnertube(
            listParam,
            originalUrl: uri.toString(),
            fallbackTitle: playlistTitle,
          );
          if (innertubePlaylist != null) return innertubePlaylist;
        }
      }

      if (fallbackVideoId == null) {
        return ResolvedLink.unsupported(
          originalUrl: uri.toString(),
          source: LinkSource.youtube,
          message: 'Could not extract a YouTube video or playlist ID from URL.',
        );
      }

      try {
        if (yt == null) {
          throw Exception('YoutubeExplode unavailable');
        }
        final video = await yt.videos
            .get(fallbackVideoId)
            .timeout(const Duration(seconds: 15));
        return ResolvedLink(
          type: ResolvedLinkType.single,
          source: LinkSource.youtube,
          originalUrl: uri.toString(),
          items: [
            _videoToMeta(
              videoId: video.id.value,
              sourceUrl: video.url,
              rawTitle: video.title,
              author: video.author,
              duration: video.duration,
              thumbnailUrl: video.thumbnails.highResUrl,
            ),
          ],
        );
      } catch (watchErr) {
        final playerResolved = await _resolveYouTubePlayerInnertube(
          fallbackVideoId,
          originalUrl: uri.toString(),
        );
        if (playerResolved != null) return playerResolved;

        // Fallback to YouTube's lightweight oEmbed endpoint if WatchPage & player fail.
        final oembed = await _resolveYouTubeOembed(
          fallbackVideoId,
          originalUrl: uri.toString(),
        );
        if (oembed != null) return oembed;

        return ResolvedLink.unsupported(
          originalUrl: uri.toString(),
          source: LinkSource.youtube,
          message: 'YouTube lookup failed: $watchErr',
        );
      }
    } catch (e) {
      return ResolvedLink.unsupported(
        originalUrl: uri.toString(),
        source: LinkSource.youtube,
        message: 'YouTube lookup failed: $e',
      );
    } finally {
      yt?.close();
    }
  }

  Future<ResolvedLink?> _resolveYouTubePlayerInnertube(
    String videoId, {
    required String originalUrl,
  }) async {
    final clients = [
      OxYoutubeClients.iosProducer,
      YoutubeApiClient.androidSdkless,
      OxYoutubeClients.androidLatest,
      OxYoutubeClients.iosLatest,
      OxYoutubeClients.androidVrLatest,
      YoutubeApiClient.ios,
    ];
    for (final client in clients) {
      try {
        final payload = Map<String, dynamic>.from(client.payload)
          ..['videoId'] = videoId
          ..putIfAbsent('contentCheckOk', () => true)
          ..putIfAbsent('racyCheckOk', () => true);
        final res = await _dio.post<dynamic>(
          client.apiUrl,
          data: payload,
          options: Options(
            sendTimeout: const Duration(seconds: 5),
            receiveTimeout: const Duration(seconds: 6),
            headers: {
              'Content-Type': 'application/json',
              ...client.headers,
            },
            validateStatus: (s) => s != null && s < 400,
          ),
        );
        final Map<String, dynamic> map = res.data is Map<String, dynamic>
            ? res.data as Map<String, dynamic>
            : json.decode(res.data.toString()) as Map<String, dynamic>;
        final details = map['videoDetails'];
        if (details is! Map<String, dynamic>) continue;
        final rawTitle = details['title']?.toString().trim();
        if (rawTitle == null || rawTitle.isEmpty) continue;

        final author = details['author']?.toString() ?? 'YouTube';
        final secs = int.tryParse(details['lengthSeconds']?.toString() ?? '');
        final thumbs =
            (details['thumbnail'] as Map<String, dynamic>?)?['thumbnails'];
        String thumb = 'https://img.youtube.com/vi/$videoId/hqdefault.jpg';
        if (thumbs is List && thumbs.isNotEmpty) {
          final lastThumb = thumbs.last;
          if (lastThumb is Map && lastThumb['url'] != null) {
            thumb = lastThumb['url'].toString();
          }
        }

        final watchUrl = 'https://www.youtube.com/watch?v=$videoId';
        return ResolvedLink(
          type: ResolvedLinkType.single,
          source: LinkSource.youtube,
          originalUrl: originalUrl,
          items: [
            _videoToMeta(
              videoId: videoId,
              sourceUrl: watchUrl,
              rawTitle: rawTitle,
              author: author,
              duration:
                  (secs != null && secs > 0) ? Duration(seconds: secs) : null,
              thumbnailUrl: thumb,
            ),
          ],
        );
      } catch (_) {
        // Try next client context.
      }
    }
    return null;
  }

  Future<ResolvedLink?> _resolveYouTubePlaylistInnertube(
    String listId, {
    required String originalUrl,
    required String fallbackTitle,
    int maxTracks = 1000,
  }) async {
    try {
      final browseId = listId.startsWith('VL') ? listId : 'VL$listId';
      String playlistTitle = fallbackTitle;
      final seenIds = <String>{};
      final items = <ResolvedTrackMeta>[];
      final seenTokens = <String>{};
      String? nextContinuation;

      for (var page = 0; page < 10 && items.length < maxTracks; page++) {
        final res = await _dio.post<dynamic>(
          'https://www.youtube.com/youtubei/v1/browse?prettyPrint=false',
          data: {
            'context': {
              'client': {
                'clientName': 'WEB',
                'clientVersion': '2.20260708.00.00',
                'hl': 'en',
                'gl': 'US',
              },
            },
            if (page == 0)
              'browseId': browseId
            else
              'continuation': nextContinuation,
          },
          options: Options(
            headers: const {
              'Content-Type': 'application/json',
              'Origin': 'https://www.youtube.com',
              'User-Agent':
                  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36',
            },
            validateStatus: (s) => s != null && s < 400,
          ),
        );
        final dynamic data = res.data is Map || res.data is List
            ? res.data
            : json.decode(res.data.toString());

        final headerTitles = <String>[];
        final legacyRenderers = <Map<String, dynamic>>[];
        final lockups = <Map<String, dynamic>>[];
        final continuations = <String>[];
        _collectPlaylistNodes(
          data,
          legacyRenderers,
          lockups,
          headerTitles,
          continuations,
        );
        if (page == 0 && headerTitles.isNotEmpty) {
          playlistTitle = headerTitles.first;
        }

        _appendYouTubePlaylistLockups(
          lockups: lockups,
          seenIds: seenIds,
          items: items,
          maxTracks: maxTracks,
        );
        _appendYouTubeLegacyRenderers(
          renderers: legacyRenderers,
          seenIds: seenIds,
          items: items,
          maxTracks: maxTracks,
        );

        nextContinuation = null;
        for (final token in continuations) {
          if (seenTokens.add(token)) {
            nextContinuation = token;
            break;
          }
        }
        if (nextContinuation == null) break;
      }

      if (items.isEmpty) return null;
      return ResolvedLink(
        type: ResolvedLinkType.playlist,
        source: LinkSource.youtube,
        originalUrl: originalUrl,
        playlistTitle: playlistTitle,
        items: items,
      );
    } catch (_) {
      return null;
    }
  }

  void _appendYouTubePlaylistLockups({
    required List<Map<String, dynamic>> lockups,
    required Set<String> seenIds,
    required List<ResolvedTrackMeta> items,
    required int maxTracks,
  }) {
    for (final lockup in lockups) {
      if (items.length >= maxTracks) break;
      final vid = lockup['contentId']?.toString();
      if (vid == null || vid.length != 11 || !seenIds.add(vid)) {
        continue;
      }
      final lockupMeta =
          (lockup['metadata'] as Map?)?['lockupMetadataViewModel'] as Map?;
      final rawTitle =
          (lockupMeta?['title'] as Map?)?['content']?.toString().trim() ??
              'YouTube Audio';

      String author = 'YouTube';
      final rows = ((lockupMeta?['metadata']
              as Map?)?['contentMetadataViewModel'] as Map?)?['metadataRows'];
      if (rows is List && rows.isNotEmpty && rows.first is Map) {
        final parts = (rows.first as Map)['metadataParts'];
        if (parts is List && parts.isNotEmpty && parts.first is Map) {
          final text = ((parts.first as Map)['text'] as Map?)?['content']
              ?.toString()
              .trim();
          if (text != null && text.isNotEmpty) {
            author = text;
          }
        }
      }

      Duration? duration;
      String thumb = 'https://img.youtube.com/vi/$vid/hqdefault.jpg';
      final thumbVm =
          (lockup['contentImage'] as Map?)?['thumbnailViewModel'] as Map?;
      final sources = (thumbVm?['image'] as Map?)?['sources'];
      if (sources is List && sources.isNotEmpty && sources.last is Map) {
        thumb = (sources.last as Map)['url']?.toString() ?? thumb;
      }
      final overlays = thumbVm?['overlays'];
      if (overlays is List) {
        for (final ov in overlays) {
          if (ov is! Map) continue;
          final badges =
              (ov['thumbnailBottomOverlayViewModel'] as Map?)?['badges'];
          if (badges is List && badges.isNotEmpty && badges.first is Map) {
            final badgeText = ((badges.first as Map)['thumbnailBadgeViewModel']
                    as Map?)?['text']
                ?.toString();
            final parsedDur = _parseColonDuration(badgeText);
            if (parsedDur != null) {
              duration = parsedDur;
              break;
            }
          }
        }
      }

      items.add(
        _videoToMeta(
          videoId: vid,
          sourceUrl: 'https://www.youtube.com/watch?v=$vid',
          rawTitle: rawTitle,
          author: author,
          duration: duration,
          thumbnailUrl: thumb,
        ),
      );
    }
  }

  void _appendYouTubeLegacyRenderers({
    required List<Map<String, dynamic>> renderers,
    required Set<String> seenIds,
    required List<ResolvedTrackMeta> items,
    required int maxTracks,
  }) {
    for (final r in renderers) {
      if (items.length >= maxTracks) break;
      final vid = r['videoId']?.toString();
      if (vid == null || vid.isEmpty || !seenIds.add(vid)) continue;
      final rawTitle = _extractInnertubeText(r['title']) ?? 'YouTube Audio';
      final author = _extractInnertubeText(r['shortBylineText']) ??
          _extractInnertubeText(r['longBylineText']) ??
          'YouTube';
      final secs = int.tryParse(r['lengthSeconds']?.toString() ?? '');
      String thumb = 'https://img.youtube.com/vi/$vid/hqdefault.jpg';
      final thumbList = (r['thumbnail'] as Map?)?['thumbnails'];
      if (thumbList is List &&
          thumbList.isNotEmpty &&
          thumbList.last is Map) {
        thumb = (thumbList.last as Map)['url']?.toString() ?? thumb;
      }
      items.add(
        _videoToMeta(
          videoId: vid,
          sourceUrl: 'https://www.youtube.com/watch?v=$vid',
          rawTitle: rawTitle,
          author: author,
          duration:
              (secs != null && secs > 0) ? Duration(seconds: secs) : null,
          thumbnailUrl: thumb,
        ),
      );
    }
  }

  static void _collectPlaylistNodes(
    dynamic node,
    List<Map<String, dynamic>> renderers,
    List<Map<String, dynamic>> lockups,
    List<String> titles,
    List<String> continuations,
  ) {
    if (node is Map) {
      final header = node['playlistHeaderRenderer'];
      if (header is Map) {
        final title = _extractInnertubeText(header['title']);
        if (title != null && title.isNotEmpty) titles.add(title);
      }
      final pageHeader = node['pageHeaderRenderer'];
      if (pageHeader is Map) {
        final pageTitle = pageHeader['pageTitle']?.toString().trim();
        if (pageTitle != null && pageTitle.isNotEmpty) titles.add(pageTitle);
      }
      final metaRenderer = node['playlistMetadataRenderer'];
      if (metaRenderer is Map) {
        final t = metaRenderer['title']?.toString().trim();
        if (t != null && t.isNotEmpty) titles.add(t);
      }
      final lv = node['lockupViewModel'];
      if (lv is Map) {
        lockups.add(Map<String, dynamic>.from(lv));
      }
      final vr = node['playlistVideoRenderer'] ?? node['playlistPanelVideoRenderer'];
      if (vr is Map) {
        renderers.add(Map<String, dynamic>.from(vr));
      }
      final contCmd = node['continuationCommand'];
      if (contCmd is Map) {
        final token = contCmd['token']?.toString().trim();
        if (token != null && token.isNotEmpty) continuations.add(token);
      }
      for (final value in node.values) {
        _collectPlaylistNodes(
          value,
          renderers,
          lockups,
          titles,
          continuations,
        );
      }
    } else if (node is List) {
      for (final item in node) {
        _collectPlaylistNodes(
          item,
          renderers,
          lockups,
          titles,
          continuations,
        );
      }
    }
  }

  static Duration? _parseColonDuration(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final parts = raw.trim().split(':');
    if (parts.length < 2 || parts.length > 3) return null;
    final nums = parts.map((p) => int.tryParse(p.trim())).toList();
    if (nums.any((n) => n == null)) return null;
    if (nums.length == 2) {
      return Duration(minutes: nums[0]!, seconds: nums[1]!);
    }
    return Duration(hours: nums[0]!, minutes: nums[1]!, seconds: nums[2]!);
  }

  static String? _extractInnertubeText(dynamic node) {
    if (node is String) return node.trim().isEmpty ? null : node.trim();
    if (node is Map) {
      final simple = node['simpleText']?.toString();
      if (simple != null && simple.trim().isNotEmpty) return simple.trim();
      final runs = node['runs'];
      if (runs is List && runs.isNotEmpty) {
        final buf = StringBuffer();
        for (final r in runs) {
          if (r is Map && r['text'] != null) buf.write(r['text']);
        }
        final joined = buf.toString().trim();
        if (joined.isNotEmpty) return joined;
      }
    }
    return null;
  }

  Future<ResolvedLink?> _resolveYouTubeOembed(
    String videoId, {
    required String originalUrl,
  }) async {
    try {
      final watchUrl = 'https://www.youtube.com/watch?v=$videoId';
      final res = await _dio.get<dynamic>(
        'https://www.youtube.com/oembed',
        queryParameters: {'url': watchUrl, 'format': 'json'},
      );
      final Map<String, dynamic> map = res.data is Map<String, dynamic>
          ? res.data as Map<String, dynamic>
          : json.decode(res.data.toString()) as Map<String, dynamic>;
      final rawTitle = map['title']?.toString() ?? 'YouTube Audio';
      final author = map['author_name']?.toString() ?? 'YouTube';
      final thumb = map['thumbnail_url']?.toString() ??
          'https://img.youtube.com/vi/$videoId/hqdefault.jpg';
      return ResolvedLink(
        type: ResolvedLinkType.single,
        source: LinkSource.youtube,
        originalUrl: originalUrl,
        items: [
          _videoToMeta(
            videoId: videoId,
            sourceUrl: watchUrl,
            rawTitle: rawTitle,
            author: author,
            duration: null,
            thumbnailUrl: thumb,
          ),
        ],
      );
    } catch (_) {
      return null;
    }
  }

  ResolvedTrackMeta _videoToMeta({
    required String videoId,
    required String sourceUrl,
    required String rawTitle,
    required String author,
    required Duration? duration,
    required String thumbnailUrl,
  }) {
    final parsed = parseArtistAndTitle(rawTitle, author);
    return ResolvedTrackMeta(
      id: _uuid.v4(),
      sourceUrl: sourceUrl,
      title: parsed.title,
      artist: parsed.artist,
      source: LinkSource.youtube,
      duration: duration,
      thumbnailUrl: thumbnailUrl,
      videoId: videoId,
    );
  }

  Future<ResolvedLink> _resolveDirect(Uri uri) async {
    try {
      final headResponse = await _dio.headUri(
        uri,
        options: Options(
          sendTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 8),
          validateStatus: (s) => s != null && s < 400,
        ),
      );
      final contentType =
          headResponse.headers.value(Headers.contentTypeHeader)?.toLowerCase() ??
              '';
      if (contentType.contains('text/html')) {
        return await _resolveGeneric(uri);
      }

      final contentLengthStr =
          headResponse.headers.value(Headers.contentLengthHeader);
      final contentLength =
          contentLengthStr == null ? null : int.tryParse(contentLengthStr);
      final title = _extractFilenameTitle(
        uri,
        headResponse.headers.value('content-disposition'),
      );
      final parsed = parseArtistAndTitle(title, uri.host);

      return ResolvedLink(
        type: ResolvedLinkType.single,
        source: LinkSource.direct,
        originalUrl: uri.toString(),
        items: [
          ResolvedTrackMeta(
            id: _uuid.v4(),
            sourceUrl: uri.toString(),
            streamUrl: uri.toString(),
            title: parsed.title,
            artist: parsed.artist,
            source: LinkSource.direct,
            contentLength: contentLength,
          ),
        ],
      );
    } on DioException catch (e) {
      // Many audio CDNs disallow HEAD (400/403/405/501) or drop HEAD sockets.
      // Probe safely via Range GET 0-0 stream before rejecting.
      if (e.response?.statusCode != 404) {
        final rangeResolved = await _probeDirectRangeGet(uri);
        if (rangeResolved != null) return rangeResolved;
      }
      return ResolvedLink.unsupported(
        originalUrl: uri.toString(),
        source: LinkSource.direct,
        message: 'Could not inspect audio URL: ${e.message ?? e.type.name}',
      );
    } catch (e) {
      return ResolvedLink.unsupported(
        originalUrl: uri.toString(),
        source: LinkSource.direct,
        message: 'Failed to check audio URL: $e',
      );
    }
  }

  Future<ResolvedLink?> _probeDirectRangeGet(Uri uri) async {
    try {
      final response = await _dio.getUri<ResponseBody>(
        uri,
        options: Options(
          responseType: ResponseType.stream,
          headers: const {'Range': 'bytes=0-0'},
          validateStatus: (s) => s != null && s < 400,
        ),
      );
      final contentType =
          response.headers.value(Headers.contentTypeHeader)?.toLowerCase() ?? '';
      // Close body stream immediately without buffering audio data.
      _discardStream(response);

      if (contentType.contains('text/html')) {
        return await _resolveGeneric(uri);
      }

      final title = _extractFilenameTitle(
        response.realUri,
        response.headers.value('content-disposition'),
      );
      final parsed = parseArtistAndTitle(title, uri.host);
      return ResolvedLink(
        type: ResolvedLinkType.single,
        source: LinkSource.direct,
        originalUrl: uri.toString(),
        items: [
          ResolvedTrackMeta(
            id: _uuid.v4(),
            sourceUrl: uri.toString(),
            streamUrl: response.realUri.toString(),
            title: parsed.title,
            artist: parsed.artist,
            source: LinkSource.direct,
          ),
        ],
      );
    } catch (_) {
      return null;
    }
  }

  void _discardStream(Response<ResponseBody> response) {
    final stream = response.data?.stream;
    if (stream == null) return;
    unawaited(stream.listen((_) {}).cancel().catchError((_) {}));
  }

  bool _isDirectMediaResponse(
    String contentType,
    Uri finalUri,
    String? disposition,
  ) {
    if (contentType.startsWith('audio/') ||
        contentType.startsWith('video/') ||
        contentType.contains('mpegurl')) {
      return true;
    }
    if (contentType.contains('octet-stream')) {
      final ext = p.extension(finalUri.path).toLowerCase();
      if (_directMediaExtensions.contains(ext)) return true;
      final lowerDisp = disposition?.toLowerCase() ?? '';
      return _directMediaExtensions.any((e) => lowerDisp.contains(e)) ||
          lowerDisp.contains('audio') ||
          lowerDisp.contains('video');
    }
    return false;
  }

  Future<ResolvedLink> _resolveGeneric(Uri uri) async {
    try {
      // Stream headers first so binary media redirects aren't buffered as UTF-8 HTML.
      final response = await _dio.getUri<ResponseBody>(
        uri,
        options: Options(
          responseType: ResponseType.stream,
          validateStatus: (s) => s != null && s < 400,
        ),
      );

      final finalUri = response.realUri;
      final finalClass = classifyUri(finalUri);
      if (finalClass.source == LinkSource.youtube) {
        _discardStream(response);
        return await _resolveYouTube(finalUri, isPlaylist: finalClass.isPlaylist);
      }
      if (finalClass.source == LinkSource.spotify) {
        _discardStream(response);
        return await _resolveSpotify(finalUri);
      }

      final contentType =
          response.headers.value(Headers.contentTypeHeader)?.toLowerCase() ?? '';
      final contentLengthStr =
          response.headers.value(Headers.contentLengthHeader);
      final contentLength =
          contentLengthStr == null ? null : int.tryParse(contentLengthStr);
      final disposition = response.headers.value('content-disposition');

      if (_isDirectMediaResponse(contentType, finalUri, disposition)) {
        _discardStream(response);
        final title = _extractFilenameTitle(finalUri, disposition);
        final parsed = parseArtistAndTitle(title, finalUri.host);
        return ResolvedLink(
          type: ResolvedLinkType.single,
          source: LinkSource.direct,
          originalUrl: uri.toString(),
          items: [
            ResolvedTrackMeta(
              id: _uuid.v4(),
              sourceUrl: uri.toString(),
              streamUrl: finalUri.toString(),
              title: parsed.title,
              artist: parsed.artist,
              source: LinkSource.direct,
              contentLength: contentLength,
            ),
          ],
        );
      }

      final body = await _readCappedText(response.data?.stream, maxBytes: 512 * 1024);
      if (body.trim().isEmpty) {
        return ResolvedLink.unsupported(
          originalUrl: uri.toString(),
          message: 'Source not supported — empty response from host.',
        );
      }

      final doc = html_parser.parse(body);

      final pageTitle = doc
              .querySelector('meta[property="og:title"]')
              ?.attributes['content'] ??
          doc.querySelector('title')?.text;
      final artist = doc
          .querySelector('meta[name="author"]')
          ?.attributes['content'];
      final rawThumb = doc
          .querySelector('meta[property="og:image"]')
          ?.attributes['content'];
      final thumbUrl =
          rawThumb == null || rawThumb.trim().isEmpty
              ? null
              : finalUri.resolve(rawThumb.trim()).toString();

      // 0. Google Drive large-file virus-scan confirmation HTML form.
      if (finalUri.host.contains('drive.google') ||
          finalUri.host.contains('drive.usercontent.google')) {
        final form = doc.querySelector('form#download-form');
        final action = form?.attributes['action'];
        if (form != null && action != null && action.isNotEmpty) {
          final params = <String, String>{};
          for (final input in form.querySelectorAll('input[name]')) {
            final name = input.attributes['name'];
            final val = input.attributes['value'] ?? '';
            if (name != null && name.isNotEmpty) params[name] = val;
          }
          final confirmUri =
              finalUri.resolve(action).replace(queryParameters: params);
          return _buildSingleGeneric(
            originalUrl: uri.toString(),
            streamUrl: confirmUri.toString(),
            rawTitle: pageTitle ?? 'Google Drive Audio',
            rawArtist: artist ?? finalUri.host,
            thumbnailUrl: thumbUrl,
            source: LinkSource.direct,
          );
        }
      }

      // 1. Multi-item RSS/podcast feed enclosures.
      final audioEnclosures = doc.querySelectorAll('enclosure').where((e) {
        final encUrl = e.attributes['url']?.trim() ?? '';
        final type = e.attributes['type']?.toLowerCase() ?? '';
        final ext = p.extension(Uri.tryParse(encUrl)?.path ?? '').toLowerCase();
        return encUrl.isNotEmpty &&
            (type.startsWith('audio/') || _directAudioExtensions.contains(ext));
      }).toList();
      if (audioEnclosures.length > 1) {
        final rssItems = <ResolvedTrackMeta>[];
        for (final enc in audioEnclosures.take(100)) {
          final streamUrl = finalUri.resolve(enc.attributes['url']!.trim()).toString();
          final itemTitle = enc.parent?.querySelector('title')?.text.trim();
          final parsed = parseArtistAndTitle(
            (itemTitle != null && itemTitle.isNotEmpty)
                ? itemTitle
                : _extractFilenameTitle(Uri.parse(streamUrl), null),
            pageTitle ?? artist ?? finalUri.host,
          );
          rssItems.add(
            ResolvedTrackMeta(
              id: _uuid.v4(),
              sourceUrl: uri.toString(),
              streamUrl: streamUrl,
              title: parsed.title,
              artist: parsed.artist,
              source: LinkSource.generic,
              thumbnailUrl: thumbUrl,
            ),
          );
        }
        if (rssItems.isNotEmpty) {
          return ResolvedLink(
            type: ResolvedLinkType.playlist,
            source: LinkSource.generic,
            originalUrl: uri.toString(),
            playlistTitle:
                (pageTitle != null && pageTitle.trim().isNotEmpty)
                    ? pageTitle.trim()
                    : finalUri.host,
            items: rssItems,
          );
        }
      }

      // 2. Direct OpenGraph / Twitter / HTML5 / single RSS enclosure audio tags.
      final audioCandidates = <String?>[
        doc
            .querySelector('meta[property="og:audio:secure_url"]')
            ?.attributes['content'],
        doc.querySelector('meta[property="og:audio"]')?.attributes['content'],
        doc
            .querySelector('meta[name="twitter:player:stream"]')
            ?.attributes['content'],
        doc.querySelector('audio')?.attributes['src'],
        doc.querySelector('audio source')?.attributes['src'],
        doc.querySelector('source[type^="audio/"]')?.attributes['src'],
        audioEnclosures.isNotEmpty ? audioEnclosures.first.attributes['url'] : null,
      ];

      for (final candidate in audioCandidates) {
        if (candidate != null && candidate.trim().isNotEmpty) {
          final resolvedStream = finalUri.resolve(candidate.trim());
          return _buildSingleGeneric(
            originalUrl: uri.toString(),
            streamUrl: resolvedStream.toString(),
            rawTitle:
                pageTitle ?? _extractFilenameTitle(resolvedStream, null),
            rawArtist: artist ?? finalUri.host,
            thumbnailUrl: thumbUrl,
          );
        }
      }

      // 3. Bandcamp `data-tralbum` track / album metadata.
      final bandcampResult = _tryResolveBandcamp(
        doc,
        finalUri: finalUri,
        originalUrl: uri.toString(),
        fallbackThumb: thumbUrl,
        fallbackArtist: artist,
      );
      if (bandcampResult != null) return bandcampResult;

      // 4. JSON-LD structured media (`AudioObject`, `MusicRecording`, `VideoObject`).
      final jsonLdResult = _tryResolveJsonLd(
        doc,
        finalUri: finalUri,
        originalUrl: uri.toString(),
        fallbackTitle: pageTitle,
        fallbackArtist: artist,
        fallbackThumb: thumbUrl,
      );
      if (jsonLdResult != null) return jsonLdResult;

      // 5. Embedded YouTube iframe inside page.
      for (final iframe in doc.querySelectorAll('iframe')) {
        final src = iframe.attributes['src'];
        if (src != null &&
            (src.contains('youtube.com/') ||
                src.contains('youtu.be/') ||
                src.contains('youtube-nocookie.com/'))) {
          final ytUri = finalUri.resolve(src);
          final resolvedYt = await _resolveYouTube(ytUri, isPlaylist: false);
          if (resolvedYt.isSupported) return resolvedYt;
        }
      }

      // 6. oEmbed discovery JSON.
      final oembedHref = (doc.querySelector(
                'link[rel="alternate"][type="application/json+oembed"]',
              ) ??
              doc.querySelector(
                'link[rel="alternate"][type="text/json+oembed"]',
              ))
          ?.attributes['href'];
      if (oembedHref != null && oembedHref.trim().isNotEmpty) {
        final oembedResult = await _tryResolveOembed(
          finalUri.resolve(oembedHref.trim()),
          originalUrl: uri.toString(),
        );
        if (oembedResult != null) return oembedResult;
      }

      // 7. OpenGraph / HTML5 Video streams (converted to M4A via FFmpeg `-vn`).
      final ogVideoType = doc
              .querySelector('meta[property="og:video:type"]')
              ?.attributes['content']
              ?.toLowerCase() ??
          '';
      final videoCandidates = <(String? url, bool fromVideoElement)>[
        (doc.querySelector('video')?.attributes['src'], true),
        (doc.querySelector('video source')?.attributes['src'], true),
        (doc.querySelector('source[type^="video/"]')?.attributes['src'], true),
        (
          doc
              .querySelector('meta[property="og:video:secure_url"]')
              ?.attributes['content'],
          false,
        ),
        (
          doc.querySelector('meta[property="og:video:url"]')?.attributes['content'],
          false,
        ),
        (
          doc.querySelector('meta[property="og:video"]')?.attributes['content'],
          false,
        ),
      ];
      for (final (candidate, fromElement) in videoCandidates) {
        if (candidate == null || candidate.trim().isEmpty) continue;
        final resolvedStream = finalUri.resolve(candidate.trim());
        final cls = classifyUri(resolvedStream);
        if (cls.source == LinkSource.youtube) {
          final ytRes =
              await _resolveYouTube(resolvedStream, isPlaylist: cls.isPlaylist);
          if (ytRes.isSupported) return ytRes;
        }
        final ext = p.extension(resolvedStream.path).toLowerCase();
        final isDeclaredMedia = fromElement ||
            _directMediaExtensions.contains(ext) ||
            ogVideoType.startsWith('video/') ||
            ogVideoType.startsWith('audio/') ||
            ogVideoType.contains('mpegurl');
        if (isDeclaredMedia) {
          return _buildSingleGeneric(
            originalUrl: uri.toString(),
            streamUrl: resolvedStream.toString(),
            rawTitle:
                pageTitle ?? _extractFilenameTitle(resolvedStream, null),
            rawArtist: artist ?? finalUri.host,
            thumbnailUrl: thumbUrl,
          );
        }
      }

      // 8. Fallback regex scan on unescaped page markup / inline script JSON.
      final unescapedBody =
          body.replaceAll(r'\/', '/').replaceAll(r'\u0026', '&');
      final regexOrder = [
        RegExp(
          r'''https?://[^\s"'<>\\]+\.(?:mp3|m4a|wav|flac|aac|ogg|opus)(?:\?[^\s"'<>\\]*)?''',
          caseSensitive: false,
        ),
        RegExp(
          r'''https?://[^\s"'<>\\]+\.m3u8(?:\?[^\s"'<>\\]*)?''',
          caseSensitive: false,
        ),
        RegExp(
          r'''https?://[^\s"'<>\\]+\.(?:mp4|m4v|webm)(?:\?[^\s"'<>\\]*)?''',
          caseSensitive: false,
        ),
      ];
      for (final regex in regexOrder) {
        final match = regex.firstMatch(unescapedBody);
        if (match != null) {
          final foundUri = Uri.parse(match.group(0)!);
          return _buildSingleGeneric(
            originalUrl: uri.toString(),
            streamUrl: foundUri.toString(),
            rawTitle: pageTitle ?? _extractFilenameTitle(foundUri, null),
            rawArtist: artist ?? finalUri.host,
            thumbnailUrl: thumbUrl,
          );
        }
      }

      return ResolvedLink.unsupported(
        originalUrl: uri.toString(),
        source: LinkSource.generic,
        message: 'Source not supported — no playable audio stream found on page.',
      );
    } catch (e) {
      return ResolvedLink.unsupported(
        originalUrl: uri.toString(),
        source: LinkSource.generic,
        message: 'Source not supported ($e).',
      );
    }
  }

  ResolvedLink _buildSingleGeneric({
    required String originalUrl,
    required String streamUrl,
    required String rawTitle,
    required String rawArtist,
    String? thumbnailUrl,
    Duration? duration,
    LinkSource source = LinkSource.generic,
  }) {
    final parsed = parseArtistAndTitle(rawTitle, rawArtist);
    return ResolvedLink(
      type: ResolvedLinkType.single,
      source: source,
      originalUrl: originalUrl,
      items: [
        ResolvedTrackMeta(
          id: _uuid.v4(),
          sourceUrl: originalUrl,
          streamUrl: streamUrl,
          title: parsed.title,
          artist: parsed.artist,
          source: source,
          duration: duration,
          thumbnailUrl: thumbnailUrl,
        ),
      ],
    );
  }

  ResolvedLink? _tryResolveBandcamp(
    dynamic doc, {
    required Uri finalUri,
    required String originalUrl,
    String? fallbackThumb,
    String? fallbackArtist,
  }) {
    try {
      final element = doc.querySelector('[data-tralbum]');
      final rawJson = element?.attributes['data-tralbum']?.toString();
      if (rawJson == null || rawJson.trim().isEmpty) return null;
      final decoded = json.decode(rawJson);
      if (decoded is! Map<String, dynamic>) return null;

      final defaultArtist =
          decoded['artist']?.toString().trim().isNotEmpty == true
              ? decoded['artist'].toString().trim()
              : (fallbackArtist ?? finalUri.host);
      final currentTitle =
          (decoded['current'] as Map?)?['title']?.toString().trim();
      final trackInfo = decoded['trackinfo'];
      if (trackInfo is! List) return null;

      final items = <ResolvedTrackMeta>[];
      for (final rawTrack in trackInfo) {
        if (rawTrack is! Map) continue;
        final fileMap = rawTrack['file'];
        if (fileMap is! Map || fileMap.isEmpty) continue;
        final streamUrl = fileMap['mp3-128']?.toString() ??
            fileMap.values
                .whereType<String>()
                .firstWhere((u) => u.startsWith('http'), orElse: () => '');
        if (streamUrl.isEmpty) continue;

        final rawTitle = rawTrack['title']?.toString() ??
            currentTitle ??
            'Bandcamp Track';
        final secs = (rawTrack['duration'] as num?)?.toDouble();
        final parsed = parseArtistAndTitle(
          rawTitle,
          rawTrack['artist']?.toString() ?? defaultArtist,
        );
        items.add(
          ResolvedTrackMeta(
            id: _uuid.v4(),
            sourceUrl: originalUrl,
            streamUrl: streamUrl,
            title: parsed.title,
            artist: parsed.artist,
            source: LinkSource.generic,
            duration: (secs != null && secs > 0)
                ? Duration(milliseconds: (secs * 1000).round())
                : null,
            thumbnailUrl: fallbackThumb,
          ),
        );
      }

      if (items.isEmpty) return null;
      if (items.length == 1) {
        return ResolvedLink(
          type: ResolvedLinkType.single,
          source: LinkSource.generic,
          originalUrl: originalUrl,
          items: items,
        );
      }
      return ResolvedLink(
        type: ResolvedLinkType.playlist,
        source: LinkSource.generic,
        originalUrl: originalUrl,
        playlistTitle:
            (currentTitle != null && currentTitle.isNotEmpty)
                ? currentTitle
                : '$defaultArtist Album',
        items: items,
      );
    } catch (_) {
      return null;
    }
  }

  ResolvedLink? _tryResolveJsonLd(
    dynamic doc, {
    required Uri finalUri,
    required String originalUrl,
    String? fallbackTitle,
    String? fallbackArtist,
    String? fallbackThumb,
  }) {
    for (final script in doc.querySelectorAll('script[type="application/ld+json"]')) {
      final raw = script.text?.toString().trim() ?? '';
      if (raw.isEmpty) continue;
      try {
        final decoded = json.decode(raw);
        final mediaMap = _findJsonLdMediaObject(decoded);
        if (mediaMap == null) continue;
        final contentUrl = mediaMap['contentUrl']?.toString() ??
            (mediaMap['associatedMedia'] is Map
                ? (mediaMap['associatedMedia'] as Map)['contentUrl']?.toString()
                : null);
        if (contentUrl == null || contentUrl.trim().isEmpty) continue;

        final resolved = finalUri.resolve(contentUrl.trim());
        final name = mediaMap['name']?.toString() ?? fallbackTitle;
        final artistObj = mediaMap['byArtist'] ?? mediaMap['author'];
        final jsonArtist = artistObj is Map
            ? artistObj['name']?.toString()
            : artistObj?.toString();
        final thumb = mediaMap['thumbnailUrl']?.toString() ?? fallbackThumb;
        final duration = _parseIso8601Duration(mediaMap['duration']?.toString());

        return _buildSingleGeneric(
          originalUrl: originalUrl,
          streamUrl: resolved.toString(),
          rawTitle: name ?? _extractFilenameTitle(resolved, null),
          rawArtist: jsonArtist ?? fallbackArtist ?? finalUri.host,
          thumbnailUrl: thumb,
          duration: duration,
        );
      } catch (_) {
        // Ignore malformed JSON-LD block and keep scanning.
      }
    }
    return null;
  }

  static Map<String, dynamic>? _findJsonLdMediaObject(dynamic node) {
    if (node is Map) {
      if (node['contentUrl'] is String &&
          (node['contentUrl'] as String).trim().isNotEmpty) {
        return Map<String, dynamic>.from(node);
      }
      for (final val in node.values) {
        final found = _findJsonLdMediaObject(val);
        if (found != null) return found;
      }
    } else if (node is List) {
      for (final item in node) {
        final found = _findJsonLdMediaObject(item);
        if (found != null) return found;
      }
    }
    return null;
  }

  static Duration? _parseIso8601Duration(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final match = RegExp(
      r'^PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+(?:\.\d+)?)S)?$',
      caseSensitive: false,
    ).firstMatch(raw.trim());
    if (match == null) return null;
    final hours = int.tryParse(match.group(1) ?? '0') ?? 0;
    final mins = int.tryParse(match.group(2) ?? '0') ?? 0;
    final secs = double.tryParse(match.group(3) ?? '0') ?? 0;
    final totalMs =
        hours * 3600000 + mins * 60000 + (secs * 1000).round();
    return totalMs > 0 ? Duration(milliseconds: totalMs) : null;
  }

  Future<String> _readCappedText(
    Stream<List<int>>? stream, {
    required int maxBytes,
  }) async {
    if (stream == null) return '';
    final bytes = <int>[];
    await for (final chunk in stream) {
      bytes.addAll(chunk);
      if (bytes.length >= maxBytes) break;
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  Future<ResolvedLink?> _tryResolveOembed(
    Uri oembedUri, {
    required String originalUrl,
  }) async {
    try {
      final res = await _dio.getUri<dynamic>(oembedUri);
      final Map<String, dynamic> jsonMap = res.data is Map<String, dynamic>
          ? res.data as Map<String, dynamic>
          : json.decode(res.data.toString()) as Map<String, dynamic>;

      final htmlSnippet = jsonMap['html']?.toString() ?? '';
      final iframeDoc = html_parser.parse(htmlSnippet);
      final iframeSrc = iframeDoc.querySelector('iframe')?.attributes['src'];
      if (iframeSrc != null &&
          (iframeSrc.contains('youtube.com/') ||
              iframeSrc.contains('youtu.be/'))) {
        final ytRes = await _resolveYouTube(
          oembedUri.resolve(iframeSrc),
          isPlaylist: false,
        );
        if (ytRes.isSupported) return ytRes;
      }

      final audioUrl =
          jsonMap['url']?.toString() ?? jsonMap['audio_url']?.toString();
      if (audioUrl != null &&
          _directAudioExtensions.contains(
              p.extension(Uri.tryParse(audioUrl)?.path ?? '').toLowerCase())) {
        final parsed = parseArtistAndTitle(
          jsonMap['title']?.toString() ?? 'Audio Track',
          jsonMap['author_name']?.toString() ?? oembedUri.host,
        );
        return ResolvedLink(
          type: ResolvedLinkType.single,
          source: LinkSource.generic,
          originalUrl: originalUrl,
          items: [
            ResolvedTrackMeta(
              id: _uuid.v4(),
              sourceUrl: originalUrl,
              streamUrl: audioUrl,
              title: parsed.title,
              artist: parsed.artist,
              source: LinkSource.generic,
              thumbnailUrl: jsonMap['thumbnail_url']?.toString(),
            ),
          ],
        );
      }
    } catch (_) {
      // Ignore oEmbed failure and allow caller fallback.
    }
    return null;
  }

  String _extractFilenameTitle(Uri uri, String? contentDisposition) {
    if (contentDisposition != null) {
      final match = RegExp(r'filename="?([^";]+)"?', caseSensitive: false)
          .firstMatch(contentDisposition);
      if (match != null) {
        final name = p.basenameWithoutExtension(match.group(1)!).trim();
        if (name.isNotEmpty) return name;
      }
    }
    if (uri.pathSegments.isNotEmpty) {
      final last = Uri.decodeComponent(uri.pathSegments.last);
      final withoutExt = p.basenameWithoutExtension(last).trim();
      if (withoutExt.isNotEmpty) return withoutExt;
    }
    return 'Audio Track';
  }
}
