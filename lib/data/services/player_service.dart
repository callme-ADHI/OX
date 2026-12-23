import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../../core/constants/ox_constants.dart';
import '../db/daos.dart';
import '../models/song.dart';

enum OxRepeatMode { off, all, one }

@immutable
class OxPlaybackSnapshot {
  const OxPlaybackSnapshot({
    this.queue = const [],
    this.currentIndex = -1,
    this.isPlaying = false,
    this.isBuffering = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.shuffleEnabled = false,
    this.repeatMode = OxRepeatMode.off,
  });

  final List<Song> queue;
  final int currentIndex;
  final bool isPlaying;
  final bool isBuffering;
  final Duration position;
  final Duration duration;
  final bool shuffleEnabled;
  final OxRepeatMode repeatMode;

  Song? get currentSong =>
      (currentIndex >= 0 && currentIndex < queue.length)
          ? queue[currentIndex]
          : null;

  double get progress {
    final totalMs = duration.inMilliseconds;
    if (totalMs <= 0) return 0.0;
    return (position.inMilliseconds / totalMs).clamp(0.0, 1.0);
  }

  OxPlaybackSnapshot copyWith({
    List<Song>? queue,
    int? currentIndex,
    bool? isPlaying,
    bool? isBuffering,
    Duration? position,
    Duration? duration,
    bool? shuffleEnabled,
    OxRepeatMode? repeatMode,
  }) {
    return OxPlaybackSnapshot(
      queue: queue ?? this.queue,
      currentIndex: currentIndex ?? this.currentIndex,
      isPlaying: isPlaying ?? this.isPlaying,
      isBuffering: isBuffering ?? this.isBuffering,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      shuffleEnabled: shuffleEnabled ?? this.shuffleEnabled,
      repeatMode: repeatMode ?? this.repeatMode,
    );
  }
}

/// Unified playback engine wrapping `just_audio` + `audio_service` + `audio_session`,
/// managing queue, shuffle/repeat, >30% play-history tracking, and last-stopped restore.
class PlayerService extends ChangeNotifier {
  PlayerService({
    required this.songDao,
    required this.profileDao,
    AudioPlayer? audioPlayer,
    this.enablePlatformPlugins = true,
  }) : _player = audioPlayer ?? (enablePlatformPlugins ? AudioPlayer() : null);

  final SongDao songDao;
  final ProfileDao profileDao;
  final AudioPlayer? _player;
  final bool enablePlatformPlugins;

  OxAudioHandler? _audioHandler;
  final math.Random _random = math.Random();
  final List<StreamSubscription<dynamic>> _subs = [];

  List<Song> _originalQueue = const [];
  OxPlaybackSnapshot _snapshot = const OxPlaybackSnapshot();
  OxPlaybackSnapshot get snapshot => _snapshot;

  Song? get currentSong => _snapshot.currentSong;
  bool get isPlaying => _snapshot.isPlaying;
  Duration get position => _snapshot.position;
  Duration get duration => _snapshot.duration;
  List<Song> get queue => _snapshot.queue;
  int get currentIndex => _snapshot.currentIndex;
  bool get shuffleEnabled => _snapshot.shuffleEnabled;
  OxRepeatMode get repeatMode => _snapshot.repeatMode;

  bool _initialized = false;
  bool _disposed = false;
  int _activeSeekDepth = 0;

  // Listen-time accounting for >30% play-count threshold.
  String? _trackedSongId;
  Duration _trackedDuration = Duration.zero;
  Duration _accumulatedListen = Duration.zero;
  DateTime? _playSliceStart;
  bool _playRecordedForTrack = false;
  DateTime _lastPersistedAt = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    if (enablePlatformPlugins) {
      try {
        final session = await AudioSession.instance;
        await session.configure(const AudioSessionConfiguration.music());
        _subs.add(
          session.becomingNoisyEventStream.listen((_) {
            pause();
          }),
        );
      } catch (_) {
        // Ignore in headless/test environments.
      }

      try {
        _audioHandler = await AudioService.init(
          builder: () => OxAudioHandler(this),
          config: const AudioServiceConfig(
            androidNotificationChannelId: 'com.ox.ox.channel.audio',
            androidNotificationChannelName: 'Ox Playback',
            androidNotificationOngoing: true,
            androidStopForegroundOnPause: true,
          ),
        );
      } catch (_) {
        // Fallback cleanly to in-process just_audio if AudioService is unavailable.
      }
    }

    if (_player != null) {
      _subs.add(_player.playingStream.listen(_handlePlayingChanged));
      _subs.add(_player.processingStateStream.listen(_handleProcessingState));
      _subs.add(_player.positionStream.listen(_handlePositionUpdate));
      _subs.add(_player.durationStream.listen(_handleDurationUpdate));
    }

    await _restoreLastStopped();
  }

  Future<void> _restoreLastStopped() async {
    try {
      final profile = await profileDao.getProfile();
      final lastId = profile.lastPlayedSongId;
      if (lastId == null) return;
      final song = await songDao.getSongById(lastId);
      if (song == null) return;

      _originalQueue = [song];
      _snapshot = _snapshot.copyWith(
        queue: [song],
        currentIndex: 0,
        position: profile.lastPlayedPosition,
        duration: song.duration,
        isPlaying: false,
      );
      _resetPlayTracking(song);
      _syncSystemMedia();
      notifyListeners();

      final file = await _resolveUriOrNull(song.filePath);
      if (file != null && _player != null) {
        try {
          await _player.setAudioSource(
            AudioSource.uri(file),
            initialPosition: profile.lastPlayedPosition,
            preload: false,
          );
        } catch (_) {
          // File may have moved or tests may mock AudioPlayer.
        }
      }
    } catch (_) {
      // Safe startup on corrupt/missing last track.
    }
  }

  Future<void> playSongList(
    List<Song> songs, {
    int initialIndex = 0,
    bool shuffle = false,
  }) async {
    if (songs.isEmpty) return;
    await _commitPlaySessionIfNeeded();

    final clampedIdx = initialIndex.clamp(0, songs.length - 1);
    _originalQueue = List<Song>.unmodifiable(songs);

    late List<Song> activeQueue;
    late int targetIndex;
    if (shuffle) {
      final chosen = songs[clampedIdx];
      final rest = List<Song>.from(songs)..removeAt(clampedIdx);
      rest.shuffle(_random);
      activeQueue = [chosen, ...rest];
      targetIndex = 0;
    } else {
      activeQueue = List<Song>.from(songs);
      targetIndex = clampedIdx;
    }

    _snapshot = _snapshot.copyWith(
      queue: activeQueue,
      currentIndex: targetIndex,
      shuffleEnabled: shuffle,
      position: Duration.zero,
    );
    notifyListeners();

    await _loadAndPlayIndex(targetIndex);
  }

  Future<void> playSingleSong(Song song) async {
    await playSongList([song], initialIndex: 0);
  }

  Future<void> jumpToQueueIndex(int index) async {
    if (index < 0 || index >= _snapshot.queue.length) return;
    await _commitPlaySessionIfNeeded();
    await _loadAndPlayIndex(index);
  }

  Future<void> _loadAndPlayIndex(
    int index, {
    Duration initialPosition = Duration.zero,
  }) async {
    if (index < 0 || index >= _snapshot.queue.length) return;
    final song = _snapshot.queue[index];

    _resetPlayTracking(song);
    _snapshot = _snapshot.copyWith(
      currentIndex: index,
      position: initialPosition,
      duration: song.duration,
    );
    _syncSystemMedia();
    notifyListeners();

    await profileDao.saveLastPlayed(song.id, initialPosition);

    final uri = await _resolveUriOrNull(song.filePath);
    if (uri != null && _player != null) {
      if (uri.scheme == 'file' && !await File.fromUri(uri).exists()) {
        return;
      }
      try {
        final loadedDuration = await _player.setAudioSource(
          AudioSource.uri(uri),
          initialPosition: initialPosition,
        );
        if (loadedDuration != null && loadedDuration > Duration.zero) {
          _trackedDuration = loadedDuration;
          _snapshot = _snapshot.copyWith(duration: loadedDuration);
          _persistDiscoveredDuration(song, loadedDuration);
          notifyListeners();
        }
        await _player.play();
      } catch (_) {
        // Keep UI responsive even if local file is unreadable or test stubbed.
      }
    }
  }

  /// Removes a deleted library song cleanly from active queues and stops playback
  /// if it was the active track.
  Future<void> removeSongFromQueue(String songId) async {
    final activeQueue = List<Song>.from(_snapshot.queue);
    final origQueue = List<Song>.from(_originalQueue);
    final removedActive = _snapshot.currentSong?.id == songId;

    activeQueue.removeWhere((s) => s.id == songId);
    origQueue.removeWhere((s) => s.id == songId);
    _originalQueue = List<Song>.unmodifiable(origQueue);

    if (activeQueue.isEmpty) {
      _snapshot = const OxPlaybackSnapshot();
      if (_player != null) {
        try {
          await _player.stop();
        } catch (_) {}
      }
      _syncSystemMedia();
      notifyListeners();
      return;
    }

    var nextIdx = _snapshot.currentIndex;
    if (removedActive) {
      nextIdx = nextIdx.clamp(0, activeQueue.length - 1);
      _snapshot = _snapshot.copyWith(queue: activeQueue, currentIndex: nextIdx);
      await _loadAndPlayIndex(nextIdx);
      return;
    }

    final currentId = _snapshot.currentSong?.id;
    nextIdx = currentId == null
        ? 0
        : activeQueue.indexWhere((s) => s.id == currentId);
    _snapshot = _snapshot.copyWith(
      queue: activeQueue,
      currentIndex: nextIdx >= 0 ? nextIdx : 0,
    );
    _syncSystemMedia();
    notifyListeners();
  }

  Future<void> play() async {
    if (_snapshot.currentSong == null) return;
    if (_player == null) {
      _snapshot = _snapshot.copyWith(isPlaying: true);
      notifyListeners();
      return;
    }
    if (_player.audioSource == null) {
      await _loadAndPlayIndex(
        _snapshot.currentIndex,
        initialPosition: _snapshot.position,
      );
      return;
    }
    try {
      await _player.play();
    } catch (_) {}
  }

  Future<void> pause() async {
    _flushPlaySlice();
    if (_player == null) {
      _snapshot = _snapshot.copyWith(isPlaying: false);
      notifyListeners();
    } else {
      try {
        await _player.pause();
      } catch (_) {}
    }
    await _persistPositionNow();
  }

  Future<void> togglePlayPause() async {
    if (_snapshot.isPlaying) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> stop() async {
    await _commitPlaySessionIfNeeded();
    if (_player != null) {
      try {
        await _player.stop();
      } catch (_) {}
    }
    _snapshot = _snapshot.copyWith(isPlaying: false, position: Duration.zero);
    _syncSystemMedia();
    notifyListeners();
    await _persistPositionNow();
  }

  Future<void> seek(Duration target) async {
    final total = _snapshot.duration;
    final clamped = total > Duration.zero
        ? Duration(
            milliseconds: target.inMilliseconds.clamp(0, total.inMilliseconds),
          )
        : (target.isNegative ? Duration.zero : target);
    _snapshot = _snapshot.copyWith(position: clamped);
    _syncSystemMedia();
    notifyListeners();
    if (_player != null) {
      _activeSeekDepth++;
      try {
        await _player.seek(clamped);
      } catch (_) {
      } finally {
        _activeSeekDepth--;
      }
    }
    if (_activeSeekDepth == 0) {
      await _persistPositionNow();
    }
  }

  /// Relative scrub in seconds (used by VinylDisk pan-angle rotation).
  Future<void> seekRelative(double deltaSeconds) async {
    final deltaMs = (deltaSeconds * 1000).round();
    final nextPos = Duration(
      milliseconds: _snapshot.position.inMilliseconds + deltaMs,
    );
    await seek(nextPos);
  }

  Future<void> next({bool fromCompletion = false}) async {
    final q = _snapshot.queue;
    if (q.isEmpty) return;

    await _commitPlaySessionIfNeeded(forceCompleted: fromCompletion);

    if (fromCompletion && _snapshot.repeatMode == OxRepeatMode.one) {
      await _loadAndPlayIndex(_snapshot.currentIndex);
      return;
    }

    final nextIdx = _snapshot.currentIndex + 1;
    if (nextIdx < q.length) {
      await _loadAndPlayIndex(nextIdx);
    } else if (_snapshot.repeatMode == OxRepeatMode.all) {
      await _loadAndPlayIndex(0);
    } else {
      await pause();
      await seek(Duration.zero);
    }
  }

  Future<void> previous() async {
    final q = _snapshot.queue;
    if (q.isEmpty) return;

    if (_snapshot.position.inSeconds > 3) {
      await seek(Duration.zero);
      return;
    }

    await _commitPlaySessionIfNeeded();

    final prevIdx = _snapshot.currentIndex - 1;
    if (prevIdx >= 0) {
      await _loadAndPlayIndex(prevIdx);
    } else if (_snapshot.repeatMode == OxRepeatMode.all) {
      await _loadAndPlayIndex(q.length - 1);
    } else {
      await seek(Duration.zero);
    }
  }

  void toggleShuffle() {
    final nextShuffle = !_snapshot.shuffleEnabled;
    final current = _snapshot.currentSong;
    if (_originalQueue.isEmpty) {
      _snapshot = _snapshot.copyWith(shuffleEnabled: nextShuffle);
      notifyListeners();
      return;
    }

    if (nextShuffle) {
      final rest = List<Song>.from(_originalQueue);
      if (current != null) {
        rest.removeWhere((s) => s.id == current.id);
        rest.shuffle(_random);
        _snapshot = _snapshot.copyWith(
          queue: [current, ...rest],
          currentIndex: 0,
          shuffleEnabled: true,
        );
      } else {
        rest.shuffle(_random);
        _snapshot = _snapshot.copyWith(
          queue: rest,
          shuffleEnabled: true,
        );
      }
    } else {
      final restoredIdx = current == null
          ? 0
          : _originalQueue.indexWhere((s) => s.id == current.id);
      _snapshot = _snapshot.copyWith(
        queue: List<Song>.from(_originalQueue),
        currentIndex: restoredIdx >= 0 ? restoredIdx : 0,
        shuffleEnabled: false,
      );
    }
    _syncSystemMedia();
    notifyListeners();
  }

  void cycleRepeatMode() {
    final nextMode = switch (_snapshot.repeatMode) {
      OxRepeatMode.off => OxRepeatMode.all,
      OxRepeatMode.all => OxRepeatMode.one,
      OxRepeatMode.one => OxRepeatMode.off,
    };
    _snapshot = _snapshot.copyWith(repeatMode: nextMode);
    _syncSystemMedia();
    notifyListeners();
  }

  void _handlePlayingChanged(bool playing) {
    if (playing) {
      _playSliceStart ??= DateTime.now();
    } else {
      _flushPlaySlice();
    }
    if (_snapshot.isPlaying != playing) {
      _snapshot = _snapshot.copyWith(isPlaying: playing);
      _syncSystemMedia();
      notifyListeners();
    }
  }

  void _handleProcessingState(ProcessingState state) {
    final buffering = state == ProcessingState.loading ||
        state == ProcessingState.buffering;
    if (_snapshot.isBuffering != buffering) {
      _snapshot = _snapshot.copyWith(isBuffering: buffering);
      _syncSystemMedia();
      notifyListeners();
    }
    if (state == ProcessingState.completed) {
      unawaited(next(fromCompletion: true));
    }
  }

  void _handlePositionUpdate(Duration pos) {
    if (_activeSeekDepth > 0) return;
    _snapshot = _snapshot.copyWith(position: pos);
    notifyListeners();

    if (_snapshot.isPlaying) {
      _flushPlaySlice();
      _playSliceStart = DateTime.now();
      unawaited(_checkThresholdPlayRecord());

      final now = DateTime.now();
      if (now.difference(_lastPersistedAt).inSeconds >= 5) {
        _lastPersistedAt = now;
        unawaited(_persistPositionNow());
      }
    }
  }

  void _handleDurationUpdate(Duration? d) {
    if (d == null || d <= Duration.zero) return;
    if (_trackedDuration != d) {
      _trackedDuration = d;
    }
    final song = _snapshot.currentSong;
    if (song != null && song.duration <= Duration.zero) {
      _persistDiscoveredDuration(song, d);
    }
    if (_snapshot.duration != d) {
      _snapshot = _snapshot.copyWith(duration: d);
      _syncSystemMedia();
      notifyListeners();
    }
  }

  void _persistDiscoveredDuration(Song song, Duration duration) {
    if (song.duration > Duration.zero || duration <= Duration.zero) return;
    final updated = song.copyWith(duration: duration);
    final idx = _snapshot.queue.indexWhere((s) => s.id == song.id);
    if (idx >= 0) {
      final q = List<Song>.from(_snapshot.queue);
      q[idx] = updated;
      _snapshot = _snapshot.copyWith(queue: q);
    }
    final origIdx = _originalQueue.indexWhere((s) => s.id == song.id);
    if (origIdx >= 0) {
      final orig = List<Song>.from(_originalQueue);
      orig[origIdx] = updated;
      _originalQueue = List<Song>.unmodifiable(orig);
    }
    unawaited(songDao.updateSongDuration(song.id, duration));
  }

  void _resetPlayTracking(Song song) {
    _trackedSongId = song.id;
    _trackedDuration = song.duration;
    _accumulatedListen = Duration.zero;
    _playSliceStart = null;
    _playRecordedForTrack = false;
  }

  void _flushPlaySlice() {
    final start = _playSliceStart;
    if (start != null) {
      final delta = DateTime.now().difference(start);
      if (!delta.isNegative && delta.inSeconds < 30) {
        _accumulatedListen += delta;
      }
      _playSliceStart = null;
    }
  }

  Future<void> _checkThresholdPlayRecord({bool forceCompleted = false}) async {
    if (_playRecordedForTrack || _trackedSongId == null) return;
    final totalMs = _trackedDuration.inMilliseconds;
    final listenedMs = _accumulatedListen.inMilliseconds;
    final fraction = totalMs > 0
        ? (listenedMs / totalMs).clamp(0.0, 1.0)
        : (listenedMs >= 5000 ? 1.0 : 0.0);

    if (forceCompleted || fraction > OxConstants.playCountThreshold) {
      _playRecordedForTrack = true;
      await songDao.recordPlay(
        _trackedSongId!,
        forceCompleted ? math.max(fraction, 0.31) : fraction,
      );
    }
  }

  Future<void> _commitPlaySessionIfNeeded({bool forceCompleted = false}) async {
    _flushPlaySlice();
    await _checkThresholdPlayRecord(forceCompleted: forceCompleted);
  }

  /// Exposed for unit testing of the >30% play-count threshold logic.
  @visibleForTesting
  Future<void> simulateListenForTest(
    Song song, {
    required Duration listened,
    bool completed = false,
  }) async {
    _resetPlayTracking(song);
    _accumulatedListen = listened;
    await _checkThresholdPlayRecord(forceCompleted: completed);
  }

  Future<void> _persistPositionNow() async {
    final song = _snapshot.currentSong;
    if (song == null) return;
    await profileDao.saveLastPlayed(song.id, _snapshot.position);
  }

  Future<Uri?> _resolveUriOrNull(String path) async {
    if (path.isEmpty) return null;
    if (path.startsWith('content://') ||
        path.startsWith('http://') ||
        path.startsWith('https://') ||
        path.startsWith('file://')) {
      return Uri.parse(path);
    }
    return Uri.file(path);
  }

  void _syncSystemMedia() {
    final handler = _audioHandler;
    if (handler == null) return;
    final song = _snapshot.currentSong;
    if (song != null) {
      handler.mediaItem.add(
        MediaItem(
          id: song.id,
          title: song.title,
          artist: song.artist,
          album: song.album,
          duration: _snapshot.duration > Duration.zero
              ? _snapshot.duration
              : song.duration,
          artUri: song.artworkPath != null && song.artworkPath!.isNotEmpty
              ? Uri.file(song.artworkPath!)
              : null,
        ),
      );
    }
    handler.queue.add(
      _snapshot.queue
          .map(
            (s) => MediaItem(
              id: s.id,
              title: s.title,
              artist: s.artist,
              duration: s.duration,
            ),
          )
          .toList(),
    );
    handler.playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          _snapshot.isPlaying ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: _snapshot.isBuffering
            ? AudioProcessingState.buffering
            : AudioProcessingState.ready,
        playing: _snapshot.isPlaying,
        updatePosition: _snapshot.position,
        queueIndex: _snapshot.currentIndex >= 0 ? _snapshot.currentIndex : 0,
      ),
    );
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
    if (_player != null) {
      unawaited(_player.dispose());
    }
    super.dispose();
  }
}

class OxAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  OxAudioHandler(this._service);

  final PlayerService _service;

  @override
  Future<void> play() => _service.play();

  @override
  Future<void> pause() => _service.pause();

  @override
  Future<void> stop() => _service.stop();

  @override
  Future<void> seek(Duration position) => _service.seek(position);

  @override
  Future<void> skipToNext() => _service.next();

  @override
  Future<void> skipToPrevious() => _service.previous();

  @override
  Future<void> skipToQueueItem(int index) => _service.jumpToQueueIndex(index);

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    _service.cycleRepeatMode();
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    _service.toggleShuffle();
  }
}
