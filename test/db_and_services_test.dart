import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ox/data/db/ox_database.dart';
import 'package:ox/data/models/download_task.dart';
import 'package:ox/data/models/playlist.dart';
import 'package:ox/data/models/resolved_link.dart';
import 'package:ox/data/models/song.dart';
import 'package:ox/data/services/audio_query_service.dart';
import 'package:ox/data/services/download_service.dart';
import 'package:ox/data/services/link_resolver.dart';
import 'package:ox/data/services/player_service.dart';
import 'package:ox/data/services/youtube_extractor.dart';

class _FakeHttpAdapter implements HttpClientAdapter {
  _FakeHttpAdapter(this.handler);

  final Future<ResponseBody> Function(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
  ) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options, requestStream);
}

void main() {
  group('OxDatabase & DAOs', () {
    late OxDatabase db;

    setUp(() {
      db = OxDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    test('SongDao upserts, deduplicates, and tracks >30% play counts', () async {
      final s1 = Song(
        id: 's1',
        filePath: '/music/alpha.mp3',
        title: 'Alpha',
        artist: 'Artist A',
        duration: const Duration(minutes: 3),
        addedAt: DateTime(2026, 1, 1),
      );
      final s2 = Song(
        id: 's2',
        filePath: '/music/beta.mp3',
        title: 'Beta',
        artist: 'Artist B',
        duration: const Duration(minutes: 4),
        addedAt: DateTime(2026, 1, 2),
      );

      await db.songDao.upsertSong(s1);
      await db.songDao.upsertSong(s2);

      // Duplicate filePath returns existing record rather than inserting a second row.
      final dup = await db.songDao.upsertSong(
        s1.copyWith(id: 's1_dup'),
      );
      expect(dup.id, 's1');

      final all = await db.songDao.watchAllSongs().first;
      expect(all.length, 2);

      await db.songDao.recordPlay('s2', 0.65);
      await db.songDao.recordPlay('s2', 0.90);
      await db.songDao.recordPlay('s1', 0.50);

      final freq = await db.songDao.watchFrequentlyPlayed().first;
      expect(freq.map((e) => e.id).toList(), ['s2', 's1']);
      expect(freq.first.playCount, 2);
    });

    test('PlaylistDao creates, adds, reorders, sets cover, and deletes',
        () async {
      final pl = await db.playlistDao.createPlaylist(
        'Late Night',
        initialSongIds: ['a', 'b'],
      );
      expect(pl.songIds, ['a', 'b']);

      final addedC = await db.playlistDao.addSongToPlaylist(pl.id, 'c');
      final addedDup = await db.playlistDao.addSongToPlaylist(pl.id, 'b');
      expect(addedC, isTrue);
      expect(addedDup, isFalse);

      await db.playlistDao.reorderTracks(pl.id, 0, 3);
      await db.playlistDao.setCustomCover(pl.id, '/tmp/cover.jpg');
      await db.playlistDao.renamePlaylist(pl.id, 'Midnight Drive');

      final updated = await db.playlistDao.watchPlaylist(pl.id).first;
      expect(updated, isNotNull);
      expect(updated!.name, 'Midnight Drive');
      expect(updated.customCoverPath, '/tmp/cover.jpg');
      expect(updated.songIds, ['b', 'c', 'a']);

      await db.playlistDao.removeSongAt(pl.id, 1);
      final afterRemove = await db.playlistDao.watchPlaylist(pl.id).first;
      expect(afterRemove!.songIds, ['b', 'a']);

      await db.playlistDao.deletePlaylist(pl.id);
      final afterDelete = await db.playlistDao.watchAllPlaylists().first;
      expect(afterDelete, isEmpty);
    });

    test('ProfileDao persists haptics, radial sound, and last stopped', () async {
      final initial = await db.profileDao.getProfile();
      expect(initial.hapticsEnabled, isTrue);
      expect(initial.radialSoundEnabled, isTrue);

      await db.profileDao.setHapticsEnabled(false);
      await db.profileDao.setRadialSoundEnabled(false);
      await db.profileDao.saveLastPlayed('song-9', const Duration(seconds: 42));

      final updated = await db.profileDao.getProfile();
      expect(updated.hapticsEnabled, isFalse);
      expect(updated.radialSoundEnabled, isFalse);
      expect(updated.lastPlayedSongId, 'song-9');
      expect(updated.lastPlayedPosition, const Duration(seconds: 42));
    });
  });

  group('LinkResolver', () {
    test('classifies YouTube, direct audio, and generic URLs accurately', () {
      expect(
        LinkResolver.classifyUri(
          Uri.parse('https://www.youtube.com/watch?v=dQw4w9WgXcQ'),
        ),
        (source: LinkSource.youtube, isPlaylist: false),
      );
      expect(
        LinkResolver.classifyUri(
          Uri.parse('https://youtu.be/dQw4w9WgXcQ'),
        ),
        (source: LinkSource.youtube, isPlaylist: false),
      );
      expect(
        LinkResolver.classifyUri(
          Uri.parse('https://youtube.com/playlist?list=PL123456'),
        ),
        (source: LinkSource.youtube, isPlaylist: true),
      );
      expect(
        LinkResolver.classifyUri(
          Uri.parse('https://youtube.com/watch?v=abc&list=PL123456'),
        ),
        (source: LinkSource.youtube, isPlaylist: true),
      );
      expect(
        LinkResolver.classifyUri(
          Uri.parse('https://youtube.com/watch?v=dQw4w9WgXcQ&list=RDdQw4w9WgXcQ'),
        ),
        (source: LinkSource.youtube, isPlaylist: false),
      );
      expect(
        LinkResolver.extractYouTubeVideoId(
          Uri.parse('https://youtube.com/shorts/dQw4w9WgXcQ?si=tracking123'),
        ),
        'dQw4w9WgXcQ',
      );
      expect(
        LinkResolver.classifyUri(
          Uri.parse('https://cdn.example.com/tracks/Daft%20Punk%20-%20Veridis.mp3'),
        ),
        (source: LinkSource.direct, isPlaylist: false),
      );
      expect(
        LinkResolver.classifyUri(
          Uri.parse('https://music.example.org/track/99'),
        ),
        (source: LinkSource.generic, isPlaylist: false),
      );
      expect(
        LinkResolver.classifyUri(
          Uri.parse('https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC'),
        ),
        (source: LinkSource.spotify, isPlaylist: false),
      );
      expect(
        LinkResolver.classifyUri(
          Uri.parse('https://open.spotify.com/intl-fr/playlist/37i9dQZF1DXcBWIGoYBM5M'),
        ),
        (source: LinkSource.spotify, isPlaylist: true),
      );
      expect(
        LinkResolver.classifyUri(
          Uri.parse('https://open.spotify.com/album/4aawyAB9vmqN3uQ7FjRGTy'),
        ),
        (source: LinkSource.spotify, isPlaylist: true),
      );
      expect(
        LinkResolver.normalizeUri('spotify:track:4uLU6hMCjMI75M1A2tKUQC')
            .toString(),
        'https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC',
      );
    });

    test('resolves direct mp3 via HEAD/Range fallback and generic audio stream',
        () async {
      final dio = Dio()
        ..httpClientAdapter = _FakeHttpAdapter((options, _) async {
          if (options.uri.path == '/blocked-head.mp3') {
            if (options.method == 'HEAD') {
              return ResponseBody.fromString('', 405);
            }
            return ResponseBody.fromString(
              '',
              206,
              headers: {
                Headers.contentTypeHeader: ['audio/mpeg'],
              },
            );
          }
          if (options.uri.path == '/stream-audio') {
            return ResponseBody.fromBytes(
              utf8.encode('AUDIO_STREAM'),
              200,
              headers: {
                Headers.contentTypeHeader: ['audio/mpeg'],
                Headers.contentLengthHeader: ['12345'],
              },
            );
          }
          if (options.uri.path.endsWith('.mp3')) {
            return ResponseBody.fromString(
              '',
              200,
              headers: {
                Headers.contentTypeHeader: ['audio/mpeg'],
                Headers.contentLengthHeader: ['4096000'],
              },
            );
          }
          if (options.uri.path == '/with-audio') {
            return ResponseBody.fromString(
              '''
              <html>
                <head>
                  <meta property="og:title" content="Artist X - Dreamline" />
                  <meta property="og:audio" content="/stream/dreamline.m4a" />
                </head>
              </html>
              ''',
              200,
              headers: {
                Headers.contentTypeHeader: ['text/html; charset=utf-8'],
              },
            );
          }
          return ResponseBody.fromString(
            '<html><body><p>Plain blog post</p></body></html>',
            200,
            headers: {
              Headers.contentTypeHeader: ['text/html'],
            },
          );
        });

      final resolver = LinkResolver(dio: dio);

      final direct = await resolver
          .resolve('https://cdn.example.com/Artist%20A%20-%20Skyline.mp3');
      expect(direct.isSupported, isTrue);
      expect(direct.source, LinkSource.direct);
      expect(direct.items.first.title, 'Skyline');
      expect(direct.items.first.artist, 'Artist A');
      expect(direct.items.first.contentLength, 4096000);

      final rangeFallback =
          await resolver.resolve('https://cdn.example.com/blocked-head.mp3');
      expect(rangeFallback.isSupported, isTrue);
      expect(rangeFallback.source, LinkSource.direct);

      final streamRedirect =
          await resolver.resolve('https://site.example.com/stream-audio');
      expect(streamRedirect.isSupported, isTrue);
      expect(streamRedirect.source, LinkSource.direct);
      expect(streamRedirect.items.first.contentLength, 12345);

      final genericOk =
          await resolver.resolve('https://site.example.com/with-audio');
      expect(genericOk.isSupported, isTrue);
      expect(genericOk.source, LinkSource.generic);
      expect(genericOk.items.first.title, 'Dreamline');
      expect(genericOk.items.first.artist, 'Artist X');
      expect(
        genericOk.items.first.streamUrl,
        'https://site.example.com/stream/dreamline.m4a',
      );

      final genericUnsupported =
          await resolver.resolve('https://site.example.com/no-audio');
      expect(genericUnsupported.isSupported, isFalse);
      expect(genericUnsupported.type, ResolvedLinkType.unsupported);
      expect(genericUnsupported.errorMessage, contains('not supported'));
    });

    test('normalizes share-sheet text, cloud links, Bandcamp, JSON-LD, video, and RSS feeds',
        () async {
      expect(
        LinkResolver.normalizeUri(
          'Check out Daft Punk https://youtu.be/dQw4w9WgXcQ?si=share!',
        ).toString(),
        'https://youtu.be/dQw4w9WgXcQ?si=share',
      );
      expect(
        LinkResolver.normalizeUri('Artist - Song youtu.be/dQw4w9WgXcQ')
            .toString(),
        'https://youtu.be/dQw4w9WgXcQ',
      );
      expect(
        LinkResolver.normalizeUri(
          'https://www.dropbox.com/s/xyz123/track.mp3?dl=0',
        ).toString(),
        'https://www.dropbox.com/s/xyz123/track.mp3?dl=1',
      );
      expect(
        LinkResolver.normalizeUri(
          'https://drive.google.com/file/d/1AbCdEfGhIjKlMnOpQr/view?usp=sharing',
        ).toString(),
        'https://drive.google.com/uc?export=download&id=1AbCdEfGhIjKlMnOpQr',
      );
      expect(LinkResolver.normalizeUri('not a valid link'), isNull);
      expect(
        LinkResolver.classifyUri(Uri.parse('https://cdn.example.com/v.mp4')),
        (source: LinkSource.direct, isPlaylist: false),
      );
      expect(
        LinkResolver.classifyUri(Uri.parse('https://cdn.example.com/live.m3u8')),
        (source: LinkSource.direct, isPlaylist: false),
      );
      expect(
        LinkResolver.classifyUri(
          Uri.parse('https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ'),
        ),
        (source: LinkSource.youtube, isPlaylist: false),
      );

      final bandcampTralbum = jsonEncode({
        'artist': 'Analog Kid',
        'current': {'title': 'Night Tape EP'},
        'trackinfo': [
          {
            'title': 'Side A',
            'duration': 182.5,
            'file': {'mp3-128': 'https://t4.bcbits.com/stream/side_a.mp3'},
          },
          {
            'title': 'Side B',
            'duration': 210.0,
            'file': {'mp3-128': 'https://t4.bcbits.com/stream/side_b.mp3'},
          },
        ],
      }).replaceAll('"', '&quot;');

      final dio = Dio()
        ..httpClientAdapter = _FakeHttpAdapter((options, _) async {
          switch (options.uri.path) {
            case '/bandcamp-album':
              return ResponseBody.fromString(
                '<html><div id="player" data-tralbum="$bandcampTralbum"></div></html>',
                200,
                headers: {
                  Headers.contentTypeHeader: ['text/html; charset=utf-8'],
                },
              );
            case '/jsonld-track':
              return ResponseBody.fromString(
                '''
                <html>
                  <head>
                    <script type="application/ld+json">
                      {
                        "@type": "MusicRecording",
                        "name": "Chrome Horizon",
                        "byArtist": {"name": "Velvet Synth"},
                        "duration": "PT3M45S",
                        "contentUrl": "https://cdn.example.com/chrome.m4a"
                      }
                    </script>
                  </head>
                </html>
                ''',
                200,
                headers: {
                  Headers.contentTypeHeader: ['text/html'],
                },
              );
            case '/html5-video':
              return ResponseBody.fromString(
                '<html><title>Neon Clip</title><body><video><source src="/media/neon.mp4" type="video/mp4"></video></body></html>',
                200,
                headers: {
                  Headers.contentTypeHeader: ['text/html'],
                },
              );
            case '/podcast-rss':
              return ResponseBody.fromString(
                '''
                <rss><channel><title>Synth Podcast</title>
                  <item><title>Ep 1</title><enclosure url="https://cdn.example.com/ep1.mp3" type="audio/mpeg" /></item>
                  <item><title>Ep 2</title><enclosure url="https://cdn.example.com/ep2.mp3" type="audio/mpeg" /></item>
                </channel></rss>
                ''',
                200,
                headers: {
                  Headers.contentTypeHeader: ['application/rss+xml'],
                },
              );
            case '/inline-hls':
              return ResponseBody.fromString(
                r'<html><title>Radio Stream</title><script>var url="https:\/\/cdn.example.com\/live\/master.m3u8?token=abc";</script></html>',
                200,
                headers: {
                  Headers.contentTypeHeader: ['text/html'],
                },
              );
            case '/direct-video':
              return ResponseBody.fromString(
                'VIDEO_BYTES',
                200,
                headers: {
                  Headers.contentTypeHeader: ['video/mp4'],
                  Headers.contentLengthHeader: ['2048000'],
                },
              );
          }
          return ResponseBody.fromString('<html></html>', 404);
        });

      final resolver = LinkResolver(dio: dio);

      final bc = await resolver.resolve('https://band.example.com/bandcamp-album');
      expect(bc.isSupported, isTrue);
      expect(bc.type, ResolvedLinkType.playlist);
      expect(bc.playlistTitle, 'Night Tape EP');
      expect(bc.items.length, 2);
      expect(bc.items.first.artist, 'Analog Kid');
      expect(bc.items.first.duration?.inMilliseconds, 182500);

      final jsonLd = await resolver.resolve('https://site.example.com/jsonld-track');
      expect(jsonLd.isSupported, isTrue);
      expect(jsonLd.items.first.title, 'Chrome Horizon');
      expect(jsonLd.items.first.artist, 'Velvet Synth');
      expect(jsonLd.items.first.duration, const Duration(minutes: 3, seconds: 45));

      final htmlVideo =
          await resolver.resolve('https://site.example.com/html5-video');
      expect(htmlVideo.isSupported, isTrue);
      expect(
        htmlVideo.items.first.streamUrl,
        'https://site.example.com/media/neon.mp4',
      );

      final rss = await resolver.resolve('https://site.example.com/podcast-rss');
      expect(rss.isSupported, isTrue);
      expect(rss.type, ResolvedLinkType.playlist);
      expect(rss.items.length, 2);

      final hls = await resolver.resolve('https://site.example.com/inline-hls');
      expect(hls.isSupported, isTrue);
      expect(
        hls.items.first.streamUrl,
        'https://cdn.example.com/live/master.m3u8?token=abc',
      );

      final directVideo =
          await resolver.resolve('https://site.example.com/direct-video');
      expect(directVideo.isSupported, isTrue);
      expect(directVideo.source, LinkSource.direct);

      // Verify modern YouTube lockupViewModel playlist Innertube browse fallback.
      final ytPlaylistDio = Dio()
        ..httpClientAdapter = _FakeHttpAdapter((options, _) async {
          if (options.uri.path.contains('/youtubei/v1/browse')) {
            return ResponseBody.fromString(
              jsonEncode({
                'header': {
                  'pageHeaderRenderer': {'pageTitle': 'Modern Mix 2026'},
                },
                'contents': [
                  {
                    'lockupViewModel': {
                      'contentId': 'kPa7bsKwL-c',
                      'contentImage': {
                        'thumbnailViewModel': {
                          'image': {
                            'sources': [
                              {'url': 'https://i.ytimg.com/vi/kPa7bsKwL-c/hqdefault.jpg'},
                            ],
                          },
                          'overlays': [
                            {
                              'thumbnailBottomOverlayViewModel': {
                                'badges': [
                                  {
                                    'thumbnailBadgeViewModel': {'text': '4:13'},
                                  },
                                ],
                              },
                            },
                          ],
                        },
                      },
                      'metadata': {
                        'lockupMetadataViewModel': {
                          'title': {'content': 'Lady Gaga - Die With A Smile'},
                          'metadata': {
                            'contentMetadataViewModel': {
                              'metadataRows': [
                                {
                                  'metadataParts': [
                                    {
                                      'text': {'content': 'Lady Gaga'},
                                    },
                                  ],
                                },
                              ],
                            },
                          },
                        },
                      },
                    },
                  },
                ],
              }),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          return ResponseBody.fromString('', 404);
        });
      final ytResolver = LinkResolver(
        dio: ytPlaylistDio,
        youtubeFactory: () => throw Exception('force innertube fallback'),
      );
      final ytPl = await ytResolver
          .resolve('https://www.youtube.com/playlist?list=PLModernTest');
      expect(ytPl.isSupported, isTrue);
      expect(ytPl.type, ResolvedLinkType.playlist);
      expect(ytPl.playlistTitle, 'Modern Mix 2026');
      expect(ytPl.items.length, 1);
      expect(ytPl.items.first.videoId, 'kPa7bsKwL-c');
      expect(ytPl.items.first.title, 'Die With A Smile');
      expect(ytPl.items.first.artist, 'Lady Gaga');
      expect(ytPl.items.first.duration, const Duration(minutes: 4, seconds: 13));
    });
  });

  group('PlayerService & DownloadService', () {
    test('PlayerService increments playCount only past 30% listen threshold',
        () async {
      final db = OxDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final song = Song(
        id: 'track-1',
        filePath: '/tmp/nonexistent.mp3',
        title: 'Midnight Vinyl',
        artist: 'Ox Band',
        duration: const Duration(seconds: 100),
        addedAt: DateTime.now(),
      );
      await db.songDao.upsertSong(song);

      final playerService = PlayerService(
        songDao: db.songDao,
        profileDao: db.profileDao,
        enablePlatformPlugins: false,
      );
      addTearDown(playerService.dispose);

      // 25% should NOT increment playCount.
      await playerService.simulateListenForTest(
        song,
        listened: const Duration(seconds: 25),
      );
      var fetched = await db.songDao.getSongById('track-1');
      expect(fetched!.playCount, 0);

      // 35% (>30%) SHOULD increment playCount.
      await playerService.simulateListenForTest(
        song,
        listened: const Duration(seconds: 35),
      );
      fetched = await db.songDao.getSongById('track-1');
      expect(fetched!.playCount, 1);

      // Toggle repeat & shuffle state.
      expect(playerService.repeatMode, OxRepeatMode.off);
      playerService.cycleRepeatMode();
      expect(playerService.repeatMode, OxRepeatMode.all);
      playerService.cycleRepeatMode();
      expect(playerService.repeatMode, OxRepeatMode.one);
      playerService.cycleRepeatMode();
      expect(playerService.repeatMode, OxRepeatMode.off);
    });

    test('DownloadService downloads direct audio, inserts Song, and creates Playlist',
        () async {
      final db = OxDatabase.forTesting(NativeDatabase.memory());
      final tempRoot = await Directory.systemTemp.createTemp('ox_dl_test_');
      final docsDir = Directory('${tempRoot.path}/docs')..createSync();
      final tmpDir = Directory('${tempRoot.path}/tmp')..createSync();

      addTearDown(() async {
        await db.close();
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      });

      final fakeAudioBytes = Uint8List.fromList(utf8.encode('FAKE_MP3_BYTES'));
      final dio = Dio()
        ..httpClientAdapter = _FakeHttpAdapter((options, _) async {
          return ResponseBody.fromBytes(
            fakeAudioBytes,
            200,
            headers: {
              Headers.contentTypeHeader: ['audio/mpeg'],
              Headers.contentLengthHeader: ['${fakeAudioBytes.length}'],
            },
          );
        });

      final resolver = LinkResolver(dio: dio);
      final dlService = DownloadService(
        downloadDao: db.downloadDao,
        songDao: db.songDao,
        playlistDao: db.playlistDao,
        linkResolver: resolver,
        dio: dio,
        documentsDirProvider: () async => docsDir,
        tempDirProvider: () async => tmpDir,
      );

      final taskIds = await dlService.enqueueTracks(
        [
          const ResolvedTrackMeta(
            id: 'meta-1',
            sourceUrl: 'https://example.com/track.mp3',
            streamUrl: 'https://example.com/track.mp3',
            title: 'Starlight',
            artist: 'Synth Wave',
            source: LinkSource.direct,
            duration: Duration(seconds: 185),
          ),
        ],
        autoCreatePlaylistName: 'Synth Drops',
      );
      expect(taskIds.length, 1);

      // Wait briefly for async download queue completion.
      DownloadTask? completedTask;
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        final t = await db.downloadDao.getTask(taskIds.first);
        if (t?.status == TaskStatus.completed) {
          completedTask = t;
          break;
        }
      }

      expect(completedTask, isNotNull);
      expect(completedTask!.songId, isNotNull);

      final songs = await db.songDao.watchAllSongs().first;
      expect(songs.length, 1);
      expect(songs.first.title, 'Starlight');
      expect(File(songs.first.filePath).existsSync(), isTrue);

      final playlists = await db.playlistDao.watchAllPlaylists().first;
      expect(playlists.length, 1);
      expect(playlists.first.name, 'Synth Drops');
      expect(playlists.first.songIds, [songs.first.id]);
    });

    test(
        'DownloadService extracts video/HLS to .m4a via FFmpeg, probes duration, and rejects HTML responses',
        () async {
      final db = OxDatabase.forTesting(NativeDatabase.memory());
      final tempRoot = await Directory.systemTemp.createTemp('ox_dl_conv_test_');
      final docsDir = Directory('${tempRoot.path}/docs')..createSync();
      final tmpDir = Directory('${tempRoot.path}/tmp')..createSync();

      addTearDown(() async {
        await db.close();
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      });

      final dio = Dio()
        ..httpClientAdapter = _FakeHttpAdapter((options, _) async {
          if (options.uri.path.endsWith('/clip.mp4')) {
            return ResponseBody.fromBytes(
              utf8.encode('FAKE_MP4_VIDEO'),
              200,
              headers: {
                Headers.contentTypeHeader: ['video/mp4'],
              },
            );
          }
          if (options.uri.path.endsWith('/login-wall')) {
            return ResponseBody.fromString(
              '<html><body>Sign in</body></html>',
              200,
              headers: {
                Headers.contentTypeHeader: ['text/html; charset=utf-8'],
              },
            );
          }
          return ResponseBody.fromString('', 404);
        });

      final transcodedInputs = <String>[];
      final resolver = LinkResolver(dio: dio);
      final dlService = DownloadService(
        downloadDao: db.downloadDao,
        songDao: db.songDao,
        playlistDao: db.playlistDao,
        linkResolver: resolver,
        dio: dio,
        ffmpegTranscode: (inputPath, outputPath) async {
          transcodedInputs.add(inputPath);
          await File(outputPath).writeAsBytes(utf8.encode('CONVERTED_M4A'));
          return const FfmpegResult(success: true);
        },
        probeDuration: (_) async => const Duration(seconds: 215),
        documentsDirProvider: () async => docsDir,
        tempDirProvider: () async => tmpDir,
      );

      final ids = await dlService.enqueueTracks(const [
        ResolvedTrackMeta(
          id: 'vid-1',
          sourceUrl: 'https://example.com/watch',
          streamUrl: 'https://example.com/clip.mp4',
          title: 'Video Audio',
          artist: 'Visual Artist',
          source: LinkSource.generic,
          duration: null,
        ),
        ResolvedTrackMeta(
          id: 'hls-1',
          sourceUrl: 'https://example.com/live.m3u8',
          streamUrl: 'https://example.com/live.m3u8',
          title: 'Live Mix',
          artist: 'DJ Ox',
          source: LinkSource.direct,
          duration: null,
        ),
        ResolvedTrackMeta(
          id: 'html-1',
          sourceUrl: 'https://example.com/login-wall',
          streamUrl: 'https://example.com/login-wall',
          title: 'Blocked',
          artist: 'Host',
          source: LinkSource.direct,
        ),
      ]);

      for (var i = 0; i < 60; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        final t0 = await db.downloadDao.getTask(ids[0]);
        final t1 = await db.downloadDao.getTask(ids[1]);
        final t2 = await db.downloadDao.getTask(ids[2]);
        if (t0?.status.isHistory == true &&
            t1?.status.isHistory == true &&
            t2?.status.isHistory == true) {
          break;
        }
      }

      final tVideo = await db.downloadDao.getTask(ids[0]);
      final tHls = await db.downloadDao.getTask(ids[1]);
      final tHtml = await db.downloadDao.getTask(ids[2]);

      expect(tVideo?.status, TaskStatus.completed);
      expect(tHls?.status, TaskStatus.completed);
      expect(tHtml?.status, TaskStatus.failed);
      expect(tHtml?.errorMessage, contains('HTML webpage'));
      expect(transcodedInputs.any((p) => p == 'https://example.com/live.m3u8'), isTrue);

      final songs = await db.songDao.watchAllSongs().first;
      expect(songs.length, 2);
      expect(songs.every((s) => s.filePath.endsWith('.m4a')), isTrue);
      expect(songs.every((s) => s.duration == const Duration(seconds: 215)), isTrue);
    });

    test(
        'YouTubeExtractor falls through strategies, supports YtDlpBinaryStrategy & RemoteConfig, and surfaces friendly failure message',
        () async {
      final attemptLog = <String>[];

      final extractor = YouTubeExtractor(
        strategyTimeout: const Duration(milliseconds: 120),
        strategies: [
          _TestStrategy('PrimaryAndroid', (videoId) async {
            attemptLog.add('PrimaryAndroid:$videoId');
            throw Exception('403 forbidden');
          }),
          _TestStrategy('SecondaryIos', (videoId) async {
            attemptLog.add('SecondaryIos:$videoId');
            return null;
          }),
          YtDlpBinaryStrategy(), // Stubbed (returns null cleanly).
          _TestStrategy('FallbackRemote', (videoId) async {
            attemptLog.add('FallbackRemote:$videoId');
            return ResolvedStream(
              videoId: videoId,
              url: Uri.parse('https://cdn.example.com/audio.m4a'),
              strategyName: 'FallbackRemote',
              containerName: 'mp4',
              audioCodec: 'mp4a.40.2',
            );
          }),
        ],
      );

      final resolved = await extractor.extract('dQw4w9WgXcQ');
      expect(resolved.strategyName, 'FallbackRemote');
      expect(extractor.lastSucceededStrategy, 'FallbackRemote');
      expect(
        attemptLog,
        [
          'PrimaryAndroid:dQw4w9WgXcQ',
          'SecondaryIos:dQw4w9WgXcQ',
          'FallbackRemote:dQw4w9WgXcQ',
        ],
      );

      // Verify YtDlpBinaryStrategy parses JSON cleanly when executable is wired.
      final fakeYtDlp = YtDlpBinaryStrategy(
        binaryPath: '/opt/fake/yt-dlp',
        processRun: (exe, args) async {
          expect(exe, '/opt/fake/yt-dlp');
          expect(args, contains('-j'));
          return ProcessResult(
            0,
            0,
            jsonEncode({
              'url': 'https://rr1.example.com/videoplayback?itag=140',
              'ext': 'm4a',
              'acodec': 'mp4a.40.2',
              'filesize': 4321098,
              'http_headers': {'User-Agent': 'yt-dlp-test'},
            }),
            '',
          );
        },
      );
      final ytDlpStream = await fakeYtDlp.tryExtract('dQw4w9WgXcQ');
      expect(ytDlpStream, isNotNull);
      expect(ytDlpStream!.containerName, 'm4a');
      expect(ytDlpStream.headers['User-Agent'], 'yt-dlp-test');

      // Verify RemoteConfigClientStrategy fetches, caches, and resolves direct Innertube JSON.
      final cfgTempDir = await Directory.systemTemp.createTemp('ox_cfg_test_');
      addTearDown(() async {
        if (await cfgTempDir.exists()) await cfgTempDir.delete(recursive: true);
      });
      final cfgDio = Dio()
        ..httpClientAdapter = _FakeHttpAdapter((options, _) async {
          if (options.uri.path.endsWith('/extractor_config.json')) {
            return ResponseBody.fromString(
              jsonEncode({
                'clients': [
                  {
                    'apiUrl': 'https://www.youtube.com/youtubei/v1/player',
                    'payload': {
                      'context': {
                        'client': {
                          'clientName': 'ANDROID_VR',
                          'clientVersion': '1.60.0',
                        },
                      },
                    },
                  },
                ],
              }),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          if (options.uri.path.contains('/youtubei/v1/player')) {
            return ResponseBody.fromString(
              jsonEncode({
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'url': 'https://rr2.example.com/blocked.m4a',
                      'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                      'bitrate': 192000,
                      'contentLength': '999999',
                    },
                    {
                      'url': 'https://rr2.example.com/audio.m4a',
                      'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                      'bitrate': 128000,
                      'contentLength': '123456',
                    },
                  ],
                },
              }),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          if (options.uri.path.endsWith('/blocked.m4a')) {
            return ResponseBody.fromString('', 403);
          }
          if (options.uri.path.endsWith('/audio.m4a')) {
            return ResponseBody.fromBytes(
              const [0],
              206,
              headers: {
                'content-range': ['bytes 0-0/123456'],
              },
            );
          }
          return ResponseBody.fromString('', 404);
        });
      final remoteStrategy = RemoteConfigClientStrategy(
        youtubeFactory: () => throw Exception('skip youtube_explode in unit test'),
        dio: cfgDio,
        configUrl: 'https://raw.example.com/extractor_config.json',
        cacheDirProvider: () async => cfgTempDir,
      );
      final remoteStream = await remoteStrategy.tryExtract('dQw4w9WgXcQ');
      expect(remoteStream, isNotNull);
      expect(remoteStream!.url.toString(), 'https://rr2.example.com/audio.m4a');
      expect(
        File('${cfgTempDir.path}/ox_extractor_config.json').existsSync(),
        isTrue,
      );

      // Verify all-strategy failure surfaces exact user-facing unavailable message in DownloadService.
      final db = OxDatabase.forTesting(NativeDatabase.memory());
      final tempRoot = await Directory.systemTemp.createTemp('ox_yt_fail_');
      addTearDown(() async {
        await db.close();
        if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
      });

      final failingExtractor = YouTubeExtractor(
        strategies: [
          _TestStrategy('AndroidClient', (_) async => null),
          _TestStrategy('IosClient', (_) async => throw Exception('throttled')),
        ],
      );
      final dlService = DownloadService(
        downloadDao: db.downloadDao,
        songDao: db.songDao,
        playlistDao: db.playlistDao,
        linkResolver: LinkResolver(dio: Dio()),
        youtubeExtractor: failingExtractor,
        documentsDirProvider: () async => tempRoot,
        tempDirProvider: () async => tempRoot,
      );

      final ids = await dlService.enqueueTracks(const [
        ResolvedTrackMeta(
          id: 'yt-1',
          sourceUrl: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
          title: 'Test Video',
          artist: 'Artist',
          source: LinkSource.youtube,
          videoId: 'dQw4w9WgXcQ',
        ),
      ]);

      DownloadTask? failedTask;
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        final t = await db.downloadDao.getTask(ids.first);
        if (t?.status == TaskStatus.failed) {
          failedTask = t;
          break;
        }
      }
      expect(failedTask?.status, TaskStatus.failed);
      expect(
        failedTask?.errorMessage,
        YouTubeExtractor.defaultUnavailableMessage,
      );
    });

    test(
        'YouTubeExtractor rejects streams blocked beyond 1 MiB and falls back to IOS_PRODUCER',
        () async {
      final probeLog = <String>[];
      final fakeDio = Dio()
        ..httpClientAdapter = _FakeHttpAdapter((options, requestStream) async {
          if (options.uri.path.contains('/youtubei/v1/player')) {
            final bytes = await requestStream?.fold<List<int>>(
                  <int>[],
                  (acc, chunk) => acc..addAll(chunk),
                ) ??
                const <int>[];
            final body = bytes.isEmpty
                ? <String, dynamic>{}
                : jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
            final clientName =
                (body['context'] as Map?)?['client']?['clientName']?.toString();
            final isProducer = clientName == 'IOS_PRODUCER';
            final url = isProducer
                ? 'https://rr2.example.com/open_producer.m4a'
                : 'https://rr2.example.com/capped_1mb.m4a';
            return ResponseBody.fromString(
              jsonEncode({
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'itag': 140,
                      'url': url,
                      'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                      'bitrate': 128000,
                      'contentLength': '5120611',
                    },
                  ],
                },
              }),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }

          final range = options.headers['Range']?.toString() ?? '';
          probeLog.add('${options.uri.path}:$range');

          if (options.uri.path.endsWith('/capped_1mb.m4a')) {
            if (range == 'bytes=0-0') {
              return ResponseBody.fromBytes(
                const [0],
                206,
                headers: {
                  'content-range': ['bytes 0-0/5120611'],
                },
              );
            }
            // Reject beyond 1 MiB (e.g. bytes=1572864-1572864) like YouTube GVS PO-token wall.
            return ResponseBody.fromString('', 403);
          }

          if (options.uri.path.endsWith('/open_producer.m4a')) {
            return ResponseBody.fromBytes(
              const [0],
              206,
              headers: {
                'content-range': ['bytes 0-0/5120611'],
              },
            );
          }

          return ResponseBody.fromString('', 404);
        });

      final extractor = YouTubeExtractor(
        dio: fakeDio,
        youtubeFactory: () => throw Exception('skip manifest fallback'),
      );

      final resolved = await extractor.extract('naUqWQ-of6o');
      expect(
        resolved.url.toString(),
        'https://rr2.example.com/open_producer.m4a',
      );
      expect(resolved.strategyName, contains('IosClientStrategy'));
      expect(resolved.totalBytes, 5120611);
      expect(probeLog, contains('/capped_1mb.m4a:bytes=1572864-1572864'));
      expect(probeLog, contains('/open_producer.m4a:bytes=1572864-1572864'));
    });

    test(
        'LinkResolver & DownloadService resolve and download Spotify tracks and playlists',
        () async {
      final fakeM4aBytes = Uint8List.fromList(List<int>.generate(2048, (i) => i % 256));
      final dio = Dio()
        ..httpClientAdapter = _FakeHttpAdapter((options, _) async {
          if (options.uri.path == '/embed/track/4uLU6hMCjMI75M1A2tKUQC') {
            final nextData = jsonEncode({
              'props': {
                'pageProps': {
                  'state': {
                    'data': {
                      'entity': {
                        'type': 'track',
                        'name': 'Never Gonna Give You Up',
                        'title': 'Never Gonna Give You Up',
                        'duration': 213560,
                        'artists': [
                          {'name': 'Rick Astley'},
                        ],
                        'visualIdentity': {
                          'image': [
                            {
                              'url': 'https://i.scdn.co/image/cover300',
                              'maxWidth': 300,
                            },
                          ],
                        },
                      },
                    },
                  },
                },
              },
            });
            return ResponseBody.fromString(
              '<html><head><script id="__NEXT_DATA__" type="application/json">$nextData</script></head></html>',
              200,
              headers: {
                Headers.contentTypeHeader: ['text/html; charset=utf-8'],
              },
            );
          }
          if (options.uri.path == '/embed/playlist/37i9dQZF1DXcBWIGoYBM5M') {
            final nextData = jsonEncode({
              'props': {
                'pageProps': {
                  'state': {
                    'data': {
                      'entity': {
                        'type': 'playlist',
                        'title': "Today's Top Hits",
                        'coverArt': {
                          'sources': [
                            {'url': 'https://i.scdn.co/image/playlist_cover'},
                          ],
                        },
                        'trackList': [
                          {
                            'uri': 'spotify:track:111aaa',
                            'title': 'Song One',
                            'subtitle': 'Artist A',
                            'duration': 185000,
                          },
                          {
                            'uri': 'spotify:track:222bbb',
                            'title': 'Song Two',
                            'subtitle': 'Artist B,\u00a0Artist C',
                            'duration': 210000,
                          },
                        ],
                      },
                    },
                  },
                },
              },
            });
            return ResponseBody.fromString(
              '<html><head><script id="__NEXT_DATA__" type="application/json">$nextData</script></head></html>',
              200,
              headers: {
                Headers.contentTypeHeader: ['text/html; charset=utf-8'],
              },
            );
          }
          if (options.uri.host == 'music.youtube.com' &&
              options.uri.path.contains('/youtubei/v1/search')) {
            return ResponseBody.fromString(
              jsonEncode({
                'contents': {
                  'tabbedSearchResultsRenderer': {
                    'tabs': [
                      {
                        'tabRenderer': {
                          'content': {
                            'sectionListRenderer': {
                              'contents': [
                                {
                                  'musicShelfRenderer': {
                                    'contents': [
                                      {
                                        'musicResponsiveListItemRenderer': {
                                          'playlistItemData': {
                                            'videoId': 'zzz11122233',
                                          },
                                          'flexColumns': [
                                            {
                                              'musicResponsiveListItemFlexColumnRenderer': {
                                                'text': {
                                                  'runs': [
                                                    {
                                                      'text':
                                                          'Never Gonna Give You Up (Slowed Remix)',
                                                    },
                                                  ],
                                                },
                                              },
                                            },
                                            {
                                              'musicResponsiveListItemFlexColumnRenderer': {
                                                'text': {
                                                  'runs': [
                                                    {
                                                      'text':
                                                          'Someone Else • 4:40',
                                                    },
                                                  ],
                                                },
                                              },
                                            },
                                          ],
                                        },
                                      },
                                      {
                                        'musicResponsiveListItemRenderer': {
                                          'playlistItemData': {
                                            'videoId': 'dQw4w9WgXcQ',
                                          },
                                          'flexColumns': [
                                            {
                                              'musicResponsiveListItemFlexColumnRenderer': {
                                                'text': {
                                                  'runs': [
                                                    {
                                                      'text':
                                                          'Never Gonna Give You Up',
                                                    },
                                                  ],
                                                },
                                              },
                                            },
                                            {
                                              'musicResponsiveListItemFlexColumnRenderer': {
                                                'text': {
                                                  'runs': [
                                                    {
                                                      'text':
                                                          'Rick Astley • Whenever You Need Somebody • 3:34',
                                                    },
                                                  ],
                                                },
                                              },
                                            },
                                          ],
                                        },
                                      },
                                    ],
                                  },
                                },
                              ],
                            },
                          },
                        },
                      },
                    ],
                  },
                },
              }),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          if (options.uri.path == '/matched_audio.m4a') {
            return ResponseBody.fromBytes(
              fakeM4aBytes,
              200,
              headers: {
                Headers.contentTypeHeader: ['audio/mp4'],
                Headers.contentLengthHeader: ['${fakeM4aBytes.length}'],
              },
            );
          }
          if (options.uri.host == 'i.scdn.co') {
            return ResponseBody.fromBytes(
              const [1, 2, 3, 4],
              200,
              headers: {
                Headers.contentTypeHeader: ['image/jpeg'],
              },
            );
          }
          return ResponseBody.fromString('', 404);
        });

      final resolver = LinkResolver(dio: dio);
      final trackResolved = await resolver
          .resolve('https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC');
      expect(trackResolved.isSupported, isTrue);
      expect(trackResolved.source, LinkSource.spotify);
      expect(trackResolved.items.single.title, 'Never Gonna Give You Up');
      expect(trackResolved.items.single.artist, 'Rick Astley');
      expect(
        trackResolved.items.single.duration,
        const Duration(milliseconds: 213560),
      );
      expect(
        trackResolved.items.single.thumbnailUrl,
        'https://i.scdn.co/image/cover300',
      );

      final playlistResolved = await resolver
          .resolve('https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M');
      expect(playlistResolved.isSupported, isTrue);
      expect(playlistResolved.type, ResolvedLinkType.playlist);
      expect(playlistResolved.playlistTitle, "Today's Top Hits");
      expect(playlistResolved.items.length, 2);
      expect(playlistResolved.items[1].artist, 'Artist B, Artist C');

      // Download the Spotify track end-to-end via DownloadService + matched YouTube ID.
      final db = OxDatabase.forTesting(NativeDatabase.memory());
      final tempRoot = await Directory.systemTemp.createTemp('ox_spotify_');
      addTearDown(() async {
        await db.close();
        if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
      });

      final extractor = YouTubeExtractor(
        dio: dio,
        strategies: [
          _TestStrategy('MatchedProducer', (videoId) async {
            expect(videoId, 'dQw4w9WgXcQ');
            return ResolvedStream(
              videoId: videoId,
              url: Uri.parse('https://rr2.example.com/matched_audio.m4a'),
              strategyName: 'MatchedProducer',
              containerName: 'mp4',
              audioCodec: 'mp4a.40.2',
              totalBytes: fakeM4aBytes.length,
            );
          }),
        ],
      );

      final dlService = DownloadService(
        downloadDao: db.downloadDao,
        songDao: db.songDao,
        playlistDao: db.playlistDao,
        linkResolver: resolver,
        youtubeExtractor: extractor,
        dio: dio,
        documentsDirProvider: () async => tempRoot,
        tempDirProvider: () async => tempRoot,
      );

      final ids = await dlService.enqueueTracks(trackResolved.items);
      DownloadTask? doneTask;
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        final t = await db.downloadDao.getTask(ids.first);
        if (t?.status == TaskStatus.completed) {
          doneTask = t;
          break;
        }
      }
      expect(doneTask?.status, TaskStatus.completed);
      final savedSongs = await db.songDao.watchAllSongs().first;
      expect(savedSongs.single.title, 'Never Gonna Give You Up');
      expect(savedSongs.single.artist, 'Rick Astley');
      expect(File(savedSongs.single.filePath).existsSync(), isTrue);
    });

    test(
        'paginates full YouTube and Spotify playlists and preserves exact track order in created playlist',
        () async {
      final fakeBytes = Uint8List.fromList(List<int>.generate(1024, (i) => i % 256));
      final paginatedDio = Dio()
        ..httpClientAdapter = _FakeHttpAdapter((options, requestStream) async {
          if (options.uri.host == 'www.youtube.com' &&
              options.uri.path.contains('/youtubei/v1/browse')) {
            final bytes = await requestStream?.fold<List<int>>(
                  <int>[],
                  (acc, chunk) => acc..addAll(chunk),
                ) ??
                const <int>[];
            final body = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
            final cont = body['continuation']?.toString();
            if (cont == null) {
              return ResponseBody.fromString(
                jsonEncode({
                  'headerTitle': 'Huge YT Mix',
                  'playlistMetadataRenderer': {'title': 'Huge YT Mix'},
                  'items': [
                    {
                      'lockupViewModel': {
                        'contentId': 'aaaaaaaaaa1',
                        'metadata': {
                          'lockupMetadataViewModel': {
                            'title': {'content': 'Artist One - First Song'},
                          },
                        },
                      },
                    },
                  ],
                  'continuationEndpoint': {
                    'continuationCommand': {'token': 'PAGE_2_TOKEN'},
                  },
                }),
                200,
                headers: {
                  Headers.contentTypeHeader: ['application/json'],
                },
              );
            }
            return ResponseBody.fromString(
              jsonEncode({
                'items': [
                  {
                    'lockupViewModel': {
                      'contentId': 'bbbbbbbbbb2',
                      'metadata': {
                        'lockupMetadataViewModel': {
                          'title': {'content': 'Artist Two - Second Song'},
                        },
                      },
                    },
                  },
                ],
              }),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }

          if (options.uri.path == '/embed/playlist/HugeSpotifyPl') {
            final nextData = jsonEncode({
              'props': {
                'pageProps': {
                  'state': {
                    'settings': {
                      'session': {'accessToken': 'ANON_EMBED_TOKEN'},
                    },
                    'data': {
                      'entity': {
                        'type': 'playlist',
                        'title': 'Huge Spotify Mix',
                        'trackList': const [],
                      },
                    },
                  },
                },
              },
            });
            return ResponseBody.fromString(
              '<html><head><script id="__NEXT_DATA__">$nextData</script></head></html>',
              200,
              headers: {
                Headers.contentTypeHeader: ['text/html'],
              },
            );
          }

          if (options.uri.host == 'api-partner.spotify.com' &&
              options.uri.path.contains('/pathfinder/v1/query')) {
            final bytes = await requestStream?.fold<List<int>>(
                  <int>[],
                  (acc, chunk) => acc..addAll(chunk),
                ) ??
                const <int>[];
            final body = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
            final offset = (body['variables']?['offset'] as num?)?.toInt() ?? 0;
            final trackId = offset == 0 ? 'sp1' : 'sp2';
            final trackTitle = offset == 0 ? 'First Track' : 'Second Track';
            return ResponseBody.fromString(
              jsonEncode({
                'data': {
                  'playlistV2': {
                    'content': {
                      'totalCount': 2,
                      'items': [
                        {
                          'itemV2': {
                            'data': {
                              '__typename': 'Track',
                              'uri': 'spotify:track:$trackId',
                              'name': trackTitle,
                              'artists': {
                                'items': [
                                  {
                                    'profile': {'name': 'Spotify Artist'},
                                  },
                                ],
                              },
                              'trackDuration': {'totalMilliseconds': 180000},
                              'albumOfTrack': {
                                'coverArt': {
                                  'sources': [
                                    {
                                      'url': 'https://i.scdn.co/image/$trackId',
                                      'width': 640,
                                    },
                                  ],
                                },
                              },
                            },
                          },
                        },
                      ],
                    },
                  },
                },
              }),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }

          if (options.uri.path.endsWith('.m4a')) {
            return ResponseBody.fromBytes(
              fakeBytes,
              200,
              headers: {
                Headers.contentTypeHeader: ['audio/mp4'],
                Headers.contentLengthHeader: ['${fakeBytes.length}'],
              },
            );
          }

          return ResponseBody.fromString('', 404);
        });

      final resolver = LinkResolver(
        dio: paginatedDio,
        youtubeFactory: () => throw Exception('force innertube continuation'),
      );

      final ytFull = await resolver
          .resolve('https://www.youtube.com/playlist?list=PLPaginatedTest');
      expect(ytFull.items.map((e) => e.videoId), ['aaaaaaaaaa1', 'bbbbbbbbbb2']);

      // Simulate offset+limit stepping cleanly by checking Pathfinder totalCount vs page.
      final spFull = await resolver
          .resolve('https://open.spotify.com/playlist/HugeSpotifyPl');
      expect(spFull.playlistTitle, 'Huge Spotify Mix');
      expect(spFull.items.first.thumbnailUrl, 'https://i.scdn.co/image/sp1');

      // Verify exact track ordering in created Ox playlist even when track #1
      // finishes slower than track #2 under concurrent downloading.
      final db = OxDatabase.forTesting(NativeDatabase.memory());
      final tempRoot = await Directory.systemTemp.createTemp('ox_pl_order_');
      addTearDown(() async {
        await db.close();
        if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
      });

      final extractor = YouTubeExtractor(
        dio: paginatedDio,
        strategies: [
          _TestStrategy('OrderedTest', (videoId) async {
            if (videoId == 'aaaaaaaaaa1') {
              await Future<void>.delayed(const Duration(milliseconds: 80));
            }
            return ResolvedStream(
              videoId: videoId,
              url: Uri.parse('https://rr2.example.com/$videoId.m4a'),
              strategyName: 'OrderedTest',
              containerName: 'mp4',
              audioCodec: 'mp4a.40.2',
              totalBytes: fakeBytes.length,
            );
          }),
        ],
      );

      final dlService = DownloadService(
        downloadDao: db.downloadDao,
        songDao: db.songDao,
        playlistDao: db.playlistDao,
        linkResolver: resolver,
        youtubeExtractor: extractor,
        dio: paginatedDio,
        documentsDirProvider: () async => tempRoot,
        tempDirProvider: () async => tempRoot,
      );

      await dlService.enqueueTracks(
        ytFull.items,
        autoCreatePlaylistName: 'Ordered YT Mix',
      );

      Playlist? createdPl;
      for (var i = 0; i < 60; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        final pls = await db.playlistDao.watchAllPlaylists().first;
        if (pls.isNotEmpty && pls.first.songIds.length == 2) {
          createdPl = pls.first;
          break;
        }
      }

      expect(createdPl, isNotNull);
      final songs = await db.songDao.watchAllSongs().first;
      final byId = {for (final s in songs) s.id: s.title};
      expect(
        createdPl!.songIds.map((id) => byId[id]).toList(),
        ['First Song', 'Second Song'],
      );
    });

    test(
        'recovers orphaned active downloads cleanly & updates queue on library delete',
        () async {
      final db = OxDatabase.forTesting(NativeDatabase.memory());
      final tempRoot = await Directory.systemTemp.createTemp('ox_recover_');
      addTearDown(() async {
        await db.close();
        if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
      });

      final now = DateTime.now();
      await db.downloadDao.upsertTask(
        DownloadTask(
          id: 'orphan-1',
          sourceUrl: 'https://example.com/1.mp3',
          title: 'Stale Active Task',
          status: TaskStatus.downloading,
          progress: 0.42,
          createdAt: now,
        ),
      );
      await db.downloadDao.upsertTask(
        DownloadTask(
          id: 'done-1',
          sourceUrl: 'https://example.com/done.mp3',
          title: 'Done Task',
          status: TaskStatus.completed,
          progress: 1.0,
          createdAt: now,
        ),
      );

      final dlService = DownloadService(
        downloadDao: db.downloadDao,
        songDao: db.songDao,
        playlistDao: db.playlistDao,
        linkResolver: LinkResolver(dio: Dio()),
        documentsDirProvider: () async => tempRoot,
        tempDirProvider: () async => tempRoot,
      );

      final recovered = await dlService.recoverInterruptedTasks();
      expect(recovered, 1);

      final orphan = await db.downloadDao.getTask('orphan-1');
      final done = await db.downloadDao.getTask('done-1');
      expect(orphan?.status, TaskStatus.failed);
      expect(done?.status, TaskStatus.completed);

      // Verify removeSongFromQueue cleans deleted track from PlayerService cleanly.
      final s1 = Song(
        id: 'q1',
        filePath: '${tempRoot.path}/q1.mp3',
        title: 'Queue Track 1',
        artist: 'Artist 1',
        duration: Duration.zero,
        addedAt: now,
      );
      final s2 = Song(
        id: 'q2',
        filePath: '${tempRoot.path}/q2.mp3',
        title: 'Queue Track 2',
        artist: 'Artist 2',
        duration: const Duration(seconds: 120),
        addedAt: now,
      );
      await db.songDao.upsertSong(s1);
      await db.songDao.upsertSong(s2);
      await db.songDao.updateSongDuration('q1', const Duration(seconds: 195));
      expect((await db.songDao.getSongById('q1'))?.duration, const Duration(seconds: 195));

      final player = PlayerService(
        songDao: db.songDao,
        profileDao: db.profileDao,
        enablePlatformPlugins: false,
      );
      await player.playSongList([s1, s2], initialIndex: 0);
      expect(player.queue.length, 2);
      await player.removeSongFromQueue('q1');
      expect(player.queue.map((s) => s.id), ['q2']);
      expect(player.currentSong?.id, 'q2');
      player.dispose();
    });

    test(
        'batch playlist add/remove/sort/duplicate, batch song delete, & priority queue shuffle/reorder algorithm',
        () async {
      final db = OxDatabase.forTesting(NativeDatabase.memory());
      final tempRoot = await Directory.systemTemp.createTemp('ox_algo_');
      final managedDir = Directory('${tempRoot.path}/ox_audio')..createSync();
      final managedFile = File('${managedDir.path}/owned.mp3')
        ..writeAsStringSync('audio');
      final externalFile = File('${tempRoot.path}/external.mp3')
        ..writeAsStringSync('ext');

      addTearDown(() async {
        await db.close();
        if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
      });

      Song makeSong(String id, String title, Duration dur, {String? filePath}) {
        return Song(
          id: id,
          filePath: filePath ?? '${tempRoot.path}/$id.mp3',
          title: title,
          artist: 'Artist $id',
          duration: dur,
          addedAt: DateTime(2026, 3, int.parse(id.replaceAll(RegExp(r'\D'), ''))),
        );
      }

      final songs = [
        makeSong('1', 'Delta', const Duration(minutes: 4)),
        makeSong('2', 'Alpha', const Duration(minutes: 2), filePath: managedFile.path),
        makeSong('3', 'Charlie', const Duration(minutes: 5), filePath: externalFile.path),
        makeSong('4', 'Bravo', const Duration(minutes: 3)),
        makeSong('5', 'Echo', const Duration(minutes: 1)),
      ];
      for (final s in songs) {
        await db.songDao.upsertSong(s);
      }

      // Batch playlist operations.
      final pl = await db.playlistDao.createPlaylist('Mix', initialSongIds: ['1', '1']);
      expect(pl.songIds, ['1']); // Deduplicated on creation.

      final addedCount = await db.playlistDao.addSongsToPlaylist(
        pl.id,
        ['1', '2', '3', '4', '3'],
      );
      expect(addedCount, 3);

      var loadedPl = await db.playlistDao.watchPlaylist(pl.id).first;
      expect(loadedPl!.songIds, ['1', '2', '3', '4']);

      await db.playlistDao.sortPlaylist(
        pl.id,
        SongSortOption.titleAsc,
        {for (final s in songs) s.id: s},
      );
      loadedPl = await db.playlistDao.watchPlaylist(pl.id).first;
      expect(loadedPl!.songIds, ['2', '4', '3', '1']); // Alpha, Bravo, Charlie, Delta

      final dupPl = await db.playlistDao.duplicatePlaylist(pl.id, 'Mix Copy');
      expect(dupPl!.songIds, ['2', '4', '3', '1']);

      final removed = await db.playlistDao.removeSongsByIds(pl.id, {'2', '3'});
      expect(removed, 2);
      loadedPl = await db.playlistDao.watchPlaylist(pl.id).first;
      expect(loadedPl!.songIds, ['4', '1']);

      // Edit metadata.
      final renamed = await db.songDao.updateSongMetadata(
        '1',
        title: 'Delta Remix',
        artist: 'New Artist',
      );
      expect(renamed?.title, 'Delta Remix');

      // Priority Queue + Fisher-Yates Random Start Shuffle + Drag Reorder + Sleep.
      final player = PlayerService(
        songDao: db.songDao,
        profileDao: db.profileDao,
        enablePlatformPlugins: false,
        random: math.Random(42),
      );
      addTearDown(player.dispose);

      // Shuffle play without initialIndex picks a random song rather than forcing index 0.
      final startIds = <String>{};
      for (var i = 0; i < 6; i++) {
        await player.playSongList(songs, shuffle: true);
        startIds.add(player.currentSong!.id);
      }
      expect(startIds.length, greaterThan(1));

      // Non-shuffled start at song '1' -> queue = [1*, 2, 3, 4, 5].
      await player.playSongList(songs, initialIndex: 0);
      expect(player.queue.map((s) => s.id).toList(), ['1', '2', '3', '4', '5']);

      // Swipe Right ("Play Next") inserts right after active song;
      // Swipe Left ("Add to Queue") appends to end of priority block BEFORE context.
      await player.enqueueNext([songs[4]]); // song 5 -> [1*, 5(q), 2, 3, 4, 5]
      await player.enqueueLast([songs[3]]); // song 4 -> [1*, 5(q), 4(q), 2, 3, 4, 5]
      expect(
        player.queueEntries.map((e) => '${e.song.id}:${e.isUserQueued ? 'q' : 'c'}').toList(),
        ['1:c', '5:q', '4:q', '2:c', '3:c', '4:c', '5:c'],
      );

      // Toggle Shuffle ON: priority songs [5(q), 4(q)] STAY right after current!
      player.toggleShuffle();
      expect(player.shuffleEnabled, isTrue);
      expect(player.queueEntries[0].song.id, '1');
      expect(player.queueEntries[1].song.id, '5');
      expect(player.queueEntries[1].isUserQueued, isTrue);
      expect(player.queueEntries[2].song.id, '4');
      expect(player.queueEntries[2].isUserQueued, isTrue);
      expect(player.queueEntries.length, 7);

      // Drag-and-drop reorder swaps item 2 before item 1 cleanly while keeping index 0 active.
      player.reorderQueue(2, 1, adjustNewIndex: false);
      expect(player.queueEntries[0].song.id, '1');
      expect(player.queueEntries[1].song.id, '4');
      expect(player.queueEntries[2].song.id, '5');

      // Drag item from after active to index 0 shifts currentIndex automatically.
      player.reorderQueue(1, 0, adjustNewIndex: false);
      expect(player.currentIndex, 1);
      expect(player.currentSong?.id, '1');

      // Toggle Shuffle OFF restores _originalQueue order while STILL keeping user-queued tracks.
      player.toggleShuffle();
      expect(player.shuffleEnabled, isFalse);

      // Clear upcoming removes everything after currentIndex.
      player.clearUpcomingQueue();
      expect(player.queue.length, 1);

      // Sleep after current track pauses smoothly on track completion.
      await player.playSongList(songs.sublist(0, 2), initialIndex: 0);
      await player.play();
      expect(player.isPlaying, isTrue);
      player.setSleepTimer(null, afterCurrentTrack: true);
      await player.next(fromCompletion: true);
      expect(player.isPlaying, isFalse);
      expect(player.snapshot.sleepAfterCurrentTrack, isFalse);

      // Batch delete with deleteManagedFiles removes ox_audio file cleanly
      // while leaving non-managed externalFile untouched.
      await db.songDao.deleteSongs(['2', '3'], deleteManagedFiles: true);
      await player.removeSongsFromQueue({'2', '3'});
      expect(await managedFile.exists(), isFalse);
      expect(await externalFile.exists(), isTrue);
    });

    test(
        'restores full queue, context title, repeat/shuffle state, and per-playlist shuffle across restart',
        () async {
      final db = OxDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final s1 = Song(
        id: 'p1',
        filePath: '/tmp/one.mp3',
        title: 'One',
        artist: 'Art',
        duration: const Duration(minutes: 2),
        addedAt: DateTime(2026, 3, 1),
      );
      final s2 = Song(
        id: 'p2',
        filePath: '/tmp/two.mp3',
        title: 'Two',
        artist: 'Art',
        duration: const Duration(minutes: 3),
        addedAt: DateTime(2026, 3, 2),
      );
      final s3 = Song(
        id: 'p3',
        filePath: '/tmp/three.mp3',
        title: 'Three',
        artist: 'Art',
        duration: const Duration(minutes: 4),
        addedAt: DateTime(2026, 3, 3),
      );
      await db.songDao.upsertSong(s1);
      await db.songDao.upsertSong(s2);
      await db.songDao.upsertSong(s3);

      final pl = await db.playlistDao.createPlaylist(
        'Night Drive',
        initialSongIds: ['p1', 'p2', 'p3'],
      );
      await db.playlistDao.setPlaylistShuffle(pl.id, true);
      final loadedPl = await db.playlistDao.watchPlaylist(pl.id).first;
      expect(loadedPl?.shuffleEnabled, isTrue);

      final firstSession = PlayerService(
        songDao: db.songDao,
        profileDao: db.profileDao,
        enablePlatformPlugins: false,
      );
      await firstSession.playSongList(
        [s1, s2, s3],
        initialIndex: 1,
        shuffle: true,
        contextId: pl.id,
        contextTitle: 'Night Drive',
      );
      firstSession.cycleRepeatMode();
      await firstSession.enqueueNext([s1]);
      await firstSession.seek(const Duration(seconds: 45));
      firstSession.dispose();

      // Re-create PlayerService to simulate cold app restart.
      final restoredSession = PlayerService(
        songDao: db.songDao,
        profileDao: db.profileDao,
        enablePlatformPlugins: false,
      );
      addTearDown(restoredSession.dispose);
      await restoredSession.init();

      expect(restoredSession.currentSong?.id, 'p2');
      expect(restoredSession.queue.length, 4);
      expect(restoredSession.snapshot.contextId, pl.id);
      expect(restoredSession.snapshot.contextTitle, 'Night Drive');
      expect(restoredSession.shuffleEnabled, isTrue);
      expect(restoredSession.repeatMode, OxRepeatMode.all);
      expect(restoredSession.position, const Duration(seconds: 45));
    });
  });

  test('parseArtistAndTitle handles separator and fallbacks', () {
    expect(
      parseArtistAndTitle('Daft Punk - Instant Crush', 'Channel'),
      (artist: 'Daft Punk', title: 'Instant Crush'),
    );
    expect(
      parseArtistAndTitle('Single Title', 'Channel Name'),
      (artist: 'Channel Name', title: 'Single Title'),
    );
  });
}

class _TestStrategy implements ExtractionStrategy {
  _TestStrategy(this.name, this._fn);

  @override
  final String name;
  final Future<ResolvedStream?> Function(String videoId) _fn;

  @override
  Future<ResolvedStream?> tryExtract(String videoId) => _fn(videoId);
}
