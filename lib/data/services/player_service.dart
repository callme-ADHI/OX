import 'dart:async';
import 'dart:convert';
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
class OxQueueEntry {
  const OxQueueEntry({
    required this.uid,
    required this.song,
    this.isUserQueued = false,
  });

  final String uid;
  final Song song;
  final bool isUserQueued;

  OxQueueEntry copyWith({
    String? uid,
    Song? song,
    bool? isUserQueued,
  }) {
    return OxQueueEntry(
      uid: uid ?? this.uid,
      song: song ?? this.song,
      isUserQueued: isUserQueued ?? this.isUserQueued,
    );
  }
}

@immutable
class OxPlaybackSnapshot {
  const OxPlaybackSnapshot({
    this.entries = const [],
    this.currentIndex = -1,
    this.isPlaying = false,
    this.isBuffering = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.shuffleEnabled = false,
    this.repeatMode = OxRepeatMode.off,
    this.contextId,
    this.contextTitle,
    this.sleepTimerRemaining,
    this.sleepAfterCurrentTrack = false,
  });

  final List<OxQueueEntry> entries;
  final int currentIndex;
  final bool isPlaying;
  final bool isBuffering;
  final Duration position;
  final Duration duration;
  final bool shuffleEnabled;
  final OxRepeatMode repeatMode;
  final String? contextId;
  final String? contextTitle;
  final Duration? sleepTimerRemaining;
  final bool sleepAfterCurrentTrack;

  List<Song> get queue => entries.map((e) => e.song).toList(growable: false);

  OxQueueEntry? get currentEntry =>
      (currentIndex >= 0 && currentIndex < entries.length)
          ? entries[currentIndex]
          : null;

  Song? get currentSong => currentEntry?.song;

  int get upNextCount =>
      (currentIndex >= 0 && entries.length > currentIndex + 1)
          ? entries.length - currentIndex - 1
          : 0;

  int get userQueuedCount {
    if (currentIndex < 0 || entries.length <= currentIndex + 1) return 0;
    var count = 0;
    for (var i = currentIndex + 1; i < entries.length; i++) {
      if (entries[i].isUserQueued) count++;
    }
    return count;
  }

  double get progress {
    final totalMs = duration.inMilliseconds;
    if (totalMs <= 0) return 0.0;
    return (position.inMilliseconds / totalMs).clamp(0.0, 1.0);
  }

  OxPlaybackSnapshot copyWith({
    List<OxQueueEntry>? entries,
    int? currentIndex,
    bool? isPlaying,
    bool? isBuffering,
    Duration? position,
    Duration? duration,
    bool? shuffleEnabled,
    OxRepeatMode? repeatMode,
    String? contextId,
    bool clearContext = false,
    String? contextTitle,
    Duration? sleepTimerRemaining,
    bool clearSleepTimer = false,
    bool? sleepAfterCurrentTrack,
  }) {
    return OxPlaybackSnapshot(
      entries: entries ?? this.entries,
      currentIndex: currentIndex ?? this.currentIndex,
      isPlaying: isPlaying ?? this.isPlaying,
      isBuffering: isBuffering ?? this.isBuffering,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      shuffleEnabled: shuffleEnabled ?? this.shuffleEnabled,
      repeatMode: repeatMode ?? this.repeatMode,
      contextId: clearContext ? null : (contextId ?? this.contextId),
      contextTitle: clearContext ? null : (contextTitle ?? this.contextTitle),
      sleepTimerRemaining: clearSleepTimer
          ? null
          : (sleepTimerRemaining ?? this.sleepTimerRemaining),
      sleepAfterCurrentTrack:
          sleepAfterCurrentTrack ?? this.sleepAfterCurrentTrack,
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
    math.Random? random,
  })  : _player = audioPlayer ?? (enablePlatformPlugins ? AudioPlayer() : null),
        _random = random ?? math.Random();

  final SongDao songDao;
  final ProfileDao profileDao;
  final AudioPlayer? _player;
  final bool enablePlatformPlugins;

  OxAudioHandler? _audioHandler;
  final math.Random _random;
  final List<StreamSubscription<dynamic>> _subs = [];
  int _uidSeq = 0;
  Timer? _sleepTimer;

  List<Song> _originalQueue = const [];
  OxPlaybackSnapshot _snapshot = const OxPlaybackSnapshot();
  OxPlaybackSnapshot get snapshot => _snapshot;

  Song? get currentSong => _snapshot.currentSong;
  bool get isPlaying => _snapshot.isPlaying;
  Duration get position => _snapshot.position;
  Duration get duration => _snapshot.duration;
  List<OxQueueEntry> get queueEntries => _snapshot.entries;
  List<Song> get queue => _snapshot.queue;
  int get currentIndex => _snapshot.currentIndex;
  bool get shuffleEnabled => _snapshot.shuffleEnabled;
  OxRepeatMode get repeatMode => _snapshot.repeatMode;

  OxQueueEntry _wrapEntry(Song song, {bool isUserQueued = false}) {
    return OxQueueEntry(
      uid: 'q_${_uidSeq++}_${song.id}',
      song: song,
      isUserQueued: isUserQueued,
    );
  }

  bool _initialized = false;
  bool _disposed = false;
  int _activeSeekDepth = 0;
  int _loadGeneration = 0;
  bool _pausedByInterruption = false;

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
        _subs.add(
          session.interruptionEventStream.listen((event) {
            if (event.begin) {
              switch (event.type) {
                case AudioInterruptionType.duck:
                  _player?.setVolume(0.28);
                case AudioInterruptionType.pause:
                case AudioInterruptionType.unknown:
                  if (_snapshot.isPlaying) {
                    _pausedByInterruption = true;
                    unawaited(pause());
                  }
              }
            } else {
              switch (event.type) {
                case AudioInterruptionType.duck:
                  _player?.setVolume(1.0);
                case AudioInterruptionType.pause:
                  if (_pausedByInterruption) {
                    _pausedByInterruption = false;
                    unawaited(play());
                  }
                case AudioInterruptionType.unknown:
                  _pausedByInterruption = false;
              }
            }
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
      _subs.add(
        _player.playbackEventStream.listen(
          (_) {},
          onError: (Object _, StackTrace _) {
            if (_snapshot.isPlaying) {
              _snapshot = _snapshot.copyWith(
                isPlaying: false,
                isBuffering: false,
              );
              _syncSystemMedia();
              notifyListeners();
            }
          },
        ),
      );
    }

    await _restoreLastStopped();
  }

  Future<void> _restoreLastStopped() async {
    try {
      final profile = await profileDao.getProfile();
      List<OxQueueEntry> restoredEntries = const [];
      List<Song> restoredOrig = const [];
      var restoredIndex = 0;
      var restoredShuffle = false;
      var restoredRepeat = OxRepeatMode.off;

      if (profile.lastQueueJson != null && profile.lastQueueJson!.isNotEmpty) {
        try {
          final raw =
              jsonDecode(profile.lastQueueJson!) as Map<String, dynamic>;
          final entryMaps =
              (raw['entries'] as List<dynamic>? ?? const <dynamic>[])
                  .whereType<Map<String, dynamic>>()
                  .toList();
          final origIds =
              (raw['originalIds'] as List<dynamic>? ?? const <dynamic>[])
                  .whereType<String>()
                  .toList();

          final neededIds = <String>{
            for (final e in entryMaps)
              if (e['id'] is String) e['id'] as String,
            ...origIds,
          };

          final songsById = <String, Song>{};
          for (final id in neededIds) {
            final fetched = await songDao.getSongById(id);
            if (fetched != null) {
              songsById[id] = fetched;
            }
          }

          restoredEntries = entryMaps
              .map((e) {
                final s = songsById[e['id']];
                if (s == null) return null;
                return _wrapEntry(
                  s,
                  isUserQueued: e['q'] == true,
                );
              })
              .whereType<OxQueueEntry>()
              .toList();

          restoredOrig = origIds
              .map((id) => songsById[id])
              .whereType<Song>()
              .toList();

          final savedIdx = raw['currentIndex'] is int
              ? raw['currentIndex'] as int
              : 0;
          if (restoredEntries.isNotEmpty) {
            restoredIndex = savedIdx.clamp(0, restoredEntries.length - 1);
            if (profile.lastPlayedSongId != null &&
                restoredEntries[restoredIndex].song.id !=
                    profile.lastPlayedSongId) {
              final exactIdx = restoredEntries.indexWhere(
                (e) => e.song.id == profile.lastPlayedSongId,
              );
              if (exactIdx >= 0) {
                restoredIndex = exactIdx;
              }
            }
          }

          restoredShuffle = raw['shuffle'] == true;
          final repeatName = raw['repeat'] as String?;
          restoredRepeat = OxRepeatMode.values.firstWhere(
            (r) => r.name == repeatName,
            orElse: () => OxRepeatMode.off,
          );
        } catch (_) {
          restoredEntries = const [];
        }
      }

      if (restoredEntries.isEmpty) {
        final lastId = profile.lastPlayedSongId;
        if (lastId == null) return;
        final song = await songDao.getSongById(lastId);
        if (song == null) return;
        restoredEntries = [_wrapEntry(song)];
        restoredOrig = [song];
        restoredIndex = 0;
      }

      final activeSong = restoredEntries[restoredIndex].song;
      _originalQueue = List<Song>.unmodifiable(
        restoredOrig.isNotEmpty
            ? restoredOrig
            : restoredEntries.map((e) => e.song),
      );
      _snapshot = _snapshot.copyWith(
        entries: List<OxQueueEntry>.unmodifiable(restoredEntries),
        currentIndex: restoredIndex,
        position: profile.lastPlayedPosition,
        duration: activeSong.duration,
        shuffleEnabled: restoredShuffle,
        repeatMode: restoredRepeat,
        contextId: profile.lastContextId,
        contextTitle: profile.lastContextTitle,
        isPlaying: false,
      );
      _resetPlayTracking(activeSong);
      _syncSystemMedia();
      notifyListeners();

      final file = await _resolveUriOrNull(activeSong.filePath);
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

  /// Replaces playback context with [songs].
  ///
  /// When [shuffle] is true and [initialIndex] is omitted, picks a random
  /// starting track rather than always playing index 0, then Fisher-Yates
  /// shuffles all remaining tracks so skips advance in random unrepeated order.
  Future<void> playSongList(
    List<Song> songs, {
    int? initialIndex,
    bool shuffle = false,
    String? contextId,
    String? contextTitle,
  }) async {
    if (songs.isEmpty) return;
    await _commitPlaySessionIfNeeded();

    _originalQueue = List<Song>.unmodifiable(songs);

    late List<OxQueueEntry> activeEntries;
    late int targetIndex;
    if (shuffle) {
      final startIdx = initialIndex != null
          ? initialIndex.clamp(0, songs.length - 1)
          : _random.nextInt(songs.length);
      final chosen = songs[startIdx];
      final rest = List<Song>.from(songs)..removeAt(startIdx);
      rest.shuffle(_random);
      activeEntries = [
        _wrapEntry(chosen),
        ...rest.map((s) => _wrapEntry(s)),
      ];
      targetIndex = 0;
    } else {
      final clampedIdx = (initialIndex ?? 0).clamp(0, songs.length - 1);
      activeEntries = songs.map((s) => _wrapEntry(s)).toList();
      targetIndex = clampedIdx;
    }

    _snapshot = _snapshot.copyWith(
      entries: activeEntries,
      currentIndex: targetIndex,
      shuffleEnabled: shuffle,
      contextId: contextId,
      contextTitle: contextTitle,
      clearContext: contextId == null && contextTitle == null,
      position: Duration.zero,
    );
    notifyListeners();

    await _loadAndPlayIndex(targetIndex);
  }

  Future<void> playSingleSong(
    Song song, {
    String? contextId,
    String? contextTitle,
  }) async {
    await playSongList(
      [song],
      initialIndex: 0,
      contextId: contextId,
      contextTitle: contextTitle,
    );
  }

  bool _isSameContext(List<Song> songs, {String? contextId}) {
    if (contextId != null &&
        _snapshot.contextId != null &&
        _snapshot.contextId != contextId) {
      return false;
    }
    if (_originalQueue.length != songs.length || songs.isEmpty) return false;
    final origIds = _originalQueue.map((s) => s.id).toSet();
    final targetIds = songs.map((s) => s.id).toSet();
    return origIds.length == targetIds.length && origIds.containsAll(targetIds);
  }

  /// Toggles shuffle cleanly: if shuffle is already on, restores normal order;
  /// if off and playback is already in [songs]'s context, shuffles in-place;
  /// otherwise starts playing [songs] from a random track in shuffled order.
  Future<void> toggleOrStartShuffle(
    List<Song> songs, {
    String? contextId,
    String? contextTitle,
  }) async {
    if (songs.isEmpty) return;
    if (_isSameContext(songs, contextId: contextId) &&
        _snapshot.currentSong != null) {
      toggleShuffle();
      return;
    }
    await playSongList(
      songs,
      shuffle: true,
      contextId: contextId,
      contextTitle: contextTitle,
    );
  }

  Future<void> _seedQueueFromIdle(List<OxQueueEntry> seeded) async {
    if (seeded.isEmpty) return;
    final first = seeded.first.song;
    _originalQueue = List<Song>.unmodifiable(seeded.map((e) => e.song));
    _resetPlayTracking(first);
    _snapshot = _snapshot.copyWith(
      entries: List<OxQueueEntry>.unmodifiable(seeded),
      currentIndex: 0,
      position: Duration.zero,
      duration: first.duration,
      isPlaying: false,
    );
    _syncSystemMedia();
    notifyListeners();

    await profileDao.saveLastPlayed(first.id, Duration.zero);
    final uri = await _resolveUriOrNull(first.filePath);
    if (uri != null && _player != null) {
      if (uri.scheme == 'file' && !await File.fromUri(uri).exists()) return;
      try {
        await _player.setAudioSource(
          AudioSource.uri(uri),
          initialPosition: Duration.zero,
          preload: false,
        );
      } catch (_) {}
    }
  }

  /// Inserts [songs] immediately after the currently playing track
  /// ("Play Next" / Swipe Right), preserving the order of [songs].
  /// When nothing is queued yet, initializes the queue paused with track 0 ready.
  Future<void> enqueueNext(List<Song> songs) async {
    if (songs.isEmpty) return;
    final newEntries =
        songs.map((s) => _wrapEntry(s, isUserQueued: true)).toList();
    if (_snapshot.entries.isEmpty || _snapshot.currentIndex < 0) {
      await _seedQueueFromIdle(newEntries);
      return;
    }

    final updated = List<OxQueueEntry>.from(_snapshot.entries);
    final insertAt = (_snapshot.currentIndex + 1).clamp(0, updated.length);
    updated.insertAll(insertAt, newEntries);

    _snapshot = _snapshot.copyWith(
      entries: List<OxQueueEntry>.unmodifiable(updated),
    );
    _syncSystemMedia();
    notifyListeners();
    unawaited(_persistPositionNow());
  }

  /// Appends [songs] at the end of the user-queued Up Next block — after any
  /// earlier manually queued songs and before background playlist/library context
  /// tracks ("Add to Queue" / Swipe Left).
  Future<void> enqueueLast(List<Song> songs) async {
    if (songs.isEmpty) return;
    final newEntries =
        songs.map((s) => _wrapEntry(s, isUserQueued: true)).toList();
    if (_snapshot.entries.isEmpty || _snapshot.currentIndex < 0) {
      await _seedQueueFromIdle(newEntries);
      return;
    }

    final updated = List<OxQueueEntry>.from(_snapshot.entries);
    var insertAt = _snapshot.currentIndex + 1;
    while (insertAt < updated.length && updated[insertAt].isUserQueued) {
      insertAt++;
    }
    updated.insertAll(insertAt, newEntries);

    _snapshot = _snapshot.copyWith(
      entries: List<OxQueueEntry>.unmodifiable(updated),
    );
    _syncSystemMedia();
    notifyListeners();
    unawaited(_persistPositionNow());
  }

  /// Drag-and-drop queue reordering that keeps playback centered on the
  /// currently playing entry's unique UID.
  void reorderQueue(
    int oldIndex,
    int newIndex, {
    bool adjustNewIndex = false,
  }) {
    final list = List<OxQueueEntry>.from(_snapshot.entries);
    if (oldIndex < 0 || oldIndex >= list.length) return;

    var targetIndex = newIndex;
    if (adjustNewIndex && targetIndex > oldIndex) {
      targetIndex -= 1;
    }
    if (targetIndex < 0 || targetIndex >= list.length || targetIndex == oldIndex) {
      return;
    }

    final currentUid = _snapshot.currentEntry?.uid;
    var moved = list.removeAt(oldIndex);

    // Compute updated current index after removal and insertion.
    list.insert(targetIndex, moved);
    final nextCurrentIdx = currentUid == null
        ? _snapshot.currentIndex
        : list.indexWhere((e) => e.uid == currentUid);

    // If an upcoming context track was dragged into Up Next, promote it to
    // user-queued so toggling Shuffle preserves the user's explicit arrangement.
    if (nextCurrentIdx >= 0 && targetIndex > nextCurrentIdx) {
      final hasContextBelow = list
          .skip(targetIndex + 1)
          .any((e) => !e.isUserQueued);
      if (moved.isUserQueued == false &&
          (hasContextBelow ||
              (targetIndex - 1 > nextCurrentIdx &&
                  list[targetIndex - 1].isUserQueued))) {
        list[targetIndex] = moved.copyWith(isUserQueued: true);
      }
    }

    _snapshot = _snapshot.copyWith(
      entries: List<OxQueueEntry>.unmodifiable(list),
      currentIndex: nextCurrentIdx >= 0 ? nextCurrentIdx : 0,
    );
    _syncSystemMedia();
    notifyListeners();
    unawaited(_persistPositionNow());
  }

  Future<void> removeQueueEntryAt(int index) async {
    final updated = List<OxQueueEntry>.from(_snapshot.entries);
    if (index < 0 || index >= updated.length) return;

    final currentUid = _snapshot.currentEntry?.uid;
    final removedCurrent = index == _snapshot.currentIndex;
    updated.removeAt(index);

    if (updated.isEmpty) {
      _snapshot = OxPlaybackSnapshot(
        shuffleEnabled: _snapshot.shuffleEnabled,
        repeatMode: _snapshot.repeatMode,
        sleepTimerRemaining: _snapshot.sleepTimerRemaining,
        sleepAfterCurrentTrack: _snapshot.sleepAfterCurrentTrack,
      );
      if (_player != null) {
        try {
          await _player.stop();
        } catch (_) {}
      }
      _syncSystemMedia();
      notifyListeners();
      return;
    }

    if (removedCurrent) {
      final nextIdx = index.clamp(0, updated.length - 1);
      _snapshot = _snapshot.copyWith(
        entries: List<OxQueueEntry>.unmodifiable(updated),
        currentIndex: nextIdx,
      );
      await _loadAndPlayIndex(nextIdx);
      return;
    }

    final nextCurrentIdx = currentUid == null
        ? 0
        : updated.indexWhere((e) => e.uid == currentUid);
    _snapshot = _snapshot.copyWith(
      entries: List<OxQueueEntry>.unmodifiable(updated),
      currentIndex: nextCurrentIdx >= 0 ? nextCurrentIdx : 0,
    );
    _syncSystemMedia();
    notifyListeners();
  }

  void clearUpcomingQueue() {
    if (_snapshot.entries.isEmpty || _snapshot.currentIndex < 0) return;
    final keepEnd = (_snapshot.currentIndex + 1).clamp(0, _snapshot.entries.length);
    if (keepEnd >= _snapshot.entries.length) return;
    final kept = _snapshot.entries.sublist(0, keepEnd);
    _snapshot = _snapshot.copyWith(
      entries: List<OxQueueEntry>.unmodifiable(kept),
    );
    _syncSystemMedia();
    notifyListeners();
  }

  Future<void> jumpToQueueIndex(int index) async {
    if (index < 0 || index >= _snapshot.entries.length) return;
    await _commitPlaySessionIfNeeded();
    await _loadAndPlayIndex(index);
  }

  Future<void> _loadAndPlayIndex(
    int index, {
    Duration initialPosition = Duration.zero,
  }) async {
    if (index < 0 || index >= _snapshot.entries.length) return;
    final gen = ++_loadGeneration;
    final song = _snapshot.entries[index].song;

    _pausedByInterruption = false;
    _resetPlayTracking(song);
    _snapshot = _snapshot.copyWith(
      currentIndex: index,
      position: initialPosition,
      duration: song.duration,
    );
    _syncSystemMedia();
    notifyListeners();

    await _persistPositionNow();
    if (gen != _loadGeneration || _disposed) return;

    final uri = await _resolveUriOrNull(song.filePath);
    if (gen != _loadGeneration || _disposed) return;
    if (uri == null || _player == null) {
      return;
    }

    if (uri.scheme == 'file' && !await File.fromUri(uri).exists()) {
      _snapshot = _snapshot.copyWith(isPlaying: false, isBuffering: false);
      _syncSystemMedia();
      notifyListeners();
      return;
    }
    if (gen != _loadGeneration || _disposed) return;

    try {
      final loadedDuration = await _player.setAudioSource(
        AudioSource.uri(uri),
        initialPosition: initialPosition,
      );
      if (gen != _loadGeneration || _disposed) return;
      if (loadedDuration != null && loadedDuration > Duration.zero) {
        _trackedDuration = loadedDuration;
        _snapshot = _snapshot.copyWith(duration: loadedDuration);
        _persistDiscoveredDuration(song, loadedDuration);
        notifyListeners();
      }
      await _player.setVolume(1.0);
      await _player.play();
    } catch (_) {
      if (gen == _loadGeneration && !_disposed) {
        _snapshot = _snapshot.copyWith(isPlaying: false, isBuffering: false);
        _syncSystemMedia();
        notifyListeners();
      }
    }
  }

  /// Removes a deleted library song cleanly from active queues and stops playback
  /// if it was the active track.
  Future<void> removeSongFromQueue(String songId) async {
    await removeSongsFromQueue({songId});
  }

  /// Batch-removes deleted library songs cleanly from active queues.
  Future<void> removeSongsFromQueue(Set<String> songIds) async {
    if (songIds.isEmpty) return;
    final activeEntries = List<OxQueueEntry>.from(_snapshot.entries);
    final origQueue = List<Song>.from(_originalQueue);
    final currentSongId = _snapshot.currentSong?.id;
    final removedActive =
        currentSongId != null && songIds.contains(currentSongId);

    activeEntries.removeWhere((e) => songIds.contains(e.song.id));
    origQueue.removeWhere((s) => songIds.contains(s.id));
    _originalQueue = List<Song>.unmodifiable(origQueue);

    if (activeEntries.isEmpty) {
      _snapshot = OxPlaybackSnapshot(
        shuffleEnabled: _snapshot.shuffleEnabled,
        repeatMode: _snapshot.repeatMode,
      );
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
      nextIdx = nextIdx.clamp(0, activeEntries.length - 1);
      _snapshot = _snapshot.copyWith(
        entries: List<OxQueueEntry>.unmodifiable(activeEntries),
        currentIndex: nextIdx,
      );
      await _loadAndPlayIndex(nextIdx);
      return;
    }

    final currentUid = _snapshot.currentEntry?.uid;
    nextIdx = currentUid == null
        ? 0
        : activeEntries.indexWhere((e) => e.uid == currentUid);
    _snapshot = _snapshot.copyWith(
      entries: List<OxQueueEntry>.unmodifiable(activeEntries),
      currentIndex: nextIdx >= 0 ? nextIdx : 0,
    );
    _syncSystemMedia();
    notifyListeners();
  }

  /// Updates an edited song's metadata in-place across active queues.
  void updateSongInQueue(Song updated) {
    var changed = false;
    final entries = _snapshot.entries.map((entry) {
      if (entry.song.id == updated.id) {
        changed = true;
        return entry.copyWith(song: updated);
      }
      return entry;
    }).toList();
    final orig = _originalQueue
        .map((s) => s.id == updated.id ? updated : s)
        .toList();
    _originalQueue = List<Song>.unmodifiable(orig);

    if (changed) {
      _snapshot = _snapshot.copyWith(
        entries: List<OxQueueEntry>.unmodifiable(entries),
      );
      _syncSystemMedia();
      notifyListeners();
    }
  }

  Future<void> play() async {
    if (_snapshot.currentSong == null) return;
    _pausedByInterruption = false;
    if (_player == null) {
      _snapshot = _snapshot.copyWith(isPlaying: true);
      notifyListeners();
      return;
    }
    if (_player.audioSource == null ||
        _player.processingState == ProcessingState.idle) {
      await _loadAndPlayIndex(
        _snapshot.currentIndex,
        initialPosition: _snapshot.position,
      );
      return;
    }
    try {
      if (_player.processingState == ProcessingState.completed) {
        await _player.seek(Duration.zero);
      }
      await _player.setVolume(1.0);
      await _player.play();
    } catch (_) {
      _snapshot = _snapshot.copyWith(isPlaying: _player.playing);
      notifyListeners();
    }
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
    final entries = _snapshot.entries;
    if (entries.isEmpty) return;

    await _commitPlaySessionIfNeeded(forceCompleted: fromCompletion);

    if (fromCompletion && _snapshot.sleepAfterCurrentTrack) {
      cancelSleepTimer();
      await pause();
      await seek(Duration.zero);
      return;
    }

    if (fromCompletion && _snapshot.repeatMode == OxRepeatMode.one) {
      await _loadAndPlayIndex(_snapshot.currentIndex);
      return;
    }

    final nextIdx = _snapshot.currentIndex + 1;
    if (nextIdx < entries.length) {
      await _loadAndPlayIndex(nextIdx);
    } else if (_snapshot.repeatMode == OxRepeatMode.all) {
      if (_snapshot.shuffleEnabled && entries.length > 1) {
        final finishedId = _snapshot.currentSong?.id;
        final contextSource = _originalQueue.isNotEmpty
            ? List<Song>.from(_originalQueue)
            : entries.map((e) => e.song).toList();
        contextSource.shuffle(_random);
        if (contextSource.length > 1 && contextSource.first.id == finishedId) {
          final swapIdx = 1 + _random.nextInt(contextSource.length - 1);
          final tmp = contextSource[0];
          contextSource[0] = contextSource[swapIdx];
          contextSource[swapIdx] = tmp;
        }
        _snapshot = _snapshot.copyWith(
          entries: List<OxQueueEntry>.unmodifiable(
            contextSource.map((s) => _wrapEntry(s)),
          ),
          currentIndex: 0,
        );
      }
      await _loadAndPlayIndex(0);
    } else {
      await pause();
      await seek(Duration.zero);
    }
  }

  Future<void> previous() async {
    final entries = _snapshot.entries;
    if (entries.isEmpty) return;

    if (_snapshot.position.inSeconds > 3) {
      await seek(Duration.zero);
      return;
    }

    await _commitPlaySessionIfNeeded();

    final prevIdx = _snapshot.currentIndex - 1;
    if (prevIdx >= 0) {
      await _loadAndPlayIndex(prevIdx);
    } else if (_snapshot.repeatMode == OxRepeatMode.all) {
      await _loadAndPlayIndex(entries.length - 1);
    } else {
      await seek(Duration.zero);
    }
  }

  /// Toggles shuffle while always preserving manually queued Up Next priority
  /// items immediately after the currently playing song.
  void toggleShuffle() {
    final nextShuffle = !_snapshot.shuffleEnabled;
    final entries = _snapshot.entries;
    final current = _snapshot.currentEntry;

    if (entries.isEmpty) {
      _snapshot = _snapshot.copyWith(shuffleEnabled: nextShuffle);
      notifyListeners();
      return;
    }

    final currentIdx = _snapshot.currentIndex.clamp(0, entries.length - 1);
    final userQueuedUpcoming = entries
        .skip(currentIdx + 1)
        .where((e) => e.isUserQueued)
        .toList();

    if (_originalQueue.isEmpty) {
      // Custom-built queue with no separate context: shuffle only non-user
      // upcoming entries while keeping active track + priority block intact.
      if (nextShuffle && current != null) {
        final rest = entries
            .skip(currentIdx + 1)
            .where((e) => !e.isUserQueued)
            .toList()
          ..shuffle(_random);
        _snapshot = _snapshot.copyWith(
          entries: List<OxQueueEntry>.unmodifiable([
            ...entries.sublist(0, currentIdx + 1),
            ...userQueuedUpcoming,
            ...rest,
          ]),
          shuffleEnabled: true,
        );
      } else {
        _snapshot = _snapshot.copyWith(shuffleEnabled: nextShuffle);
      }
      _syncSystemMedia();
      notifyListeners();
      return;
    }

    if (nextShuffle) {
      final restSongs = List<Song>.from(_originalQueue);
      if (current != null) {
        final removeIdx =
            restSongs.indexWhere((s) => s.id == current.song.id);
        if (removeIdx >= 0) {
          restSongs.removeAt(removeIdx);
        }
        restSongs.shuffle(_random);
        _snapshot = _snapshot.copyWith(
          entries: List<OxQueueEntry>.unmodifiable([
            current,
            ...userQueuedUpcoming,
            ...restSongs.map((s) => _wrapEntry(s)),
          ]),
          currentIndex: 0,
          shuffleEnabled: true,
        );
      } else {
        restSongs.shuffle(_random);
        _snapshot = _snapshot.copyWith(
          entries: List<OxQueueEntry>.unmodifiable([
            ...userQueuedUpcoming,
            ...restSongs.map((s) => _wrapEntry(s)),
          ]),
          shuffleEnabled: true,
        );
      }
    } else {
      final restoredIdx = current == null
          ? 0
          : _originalQueue.indexWhere((s) => s.id == current.song.id);
      if (restoredIdx >= 0 && current != null) {
        final before = _originalQueue
            .sublist(0, restoredIdx)
            .map((s) => _wrapEntry(s))
            .toList();
        final after = _originalQueue
            .sublist(restoredIdx + 1)
            .map((s) => _wrapEntry(s))
            .toList();
        _snapshot = _snapshot.copyWith(
          entries: List<OxQueueEntry>.unmodifiable([
            ...before,
            current,
            ...userQueuedUpcoming,
            ...after,
          ]),
          currentIndex: before.length,
          shuffleEnabled: false,
        );
      } else {
        _snapshot = _snapshot.copyWith(
          entries: List<OxQueueEntry>.unmodifiable([
            ?current,
            ...userQueuedUpcoming,
            ..._originalQueue.map((s) => _wrapEntry(s)),
          ]),
          currentIndex: 0,
          shuffleEnabled: false,
        );
      }
    }
    _syncSystemMedia();
    notifyListeners();
  }

  /// Configures a playback sleep timer or sets pause at end of current song.
  void setSleepTimer(
    Duration? duration, {
    bool afterCurrentTrack = false,
  }) {
    _sleepTimer?.cancel();
    _sleepTimer = null;

    if (afterCurrentTrack) {
      _snapshot = _snapshot.copyWith(
        clearSleepTimer: true,
        sleepAfterCurrentTrack: true,
      );
      notifyListeners();
      return;
    }

    if (duration == null || duration <= Duration.zero) {
      _snapshot = _snapshot.copyWith(
        clearSleepTimer: true,
        sleepAfterCurrentTrack: false,
      );
      notifyListeners();
      return;
    }

    var remaining = duration;
    _snapshot = _snapshot.copyWith(
      sleepTimerRemaining: remaining,
      sleepAfterCurrentTrack: false,
    );
    notifyListeners();

    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_disposed) {
        timer.cancel();
        return;
      }
      remaining -= const Duration(seconds: 1);
      if (remaining <= Duration.zero) {
        timer.cancel();
        _sleepTimer = null;
        _snapshot = _snapshot.copyWith(
          clearSleepTimer: true,
          sleepAfterCurrentTrack: false,
        );
        notifyListeners();
        unawaited(pause());
      } else {
        _snapshot = _snapshot.copyWith(sleepTimerRemaining: remaining);
        notifyListeners();
      }
    });
  }

  void cancelSleepTimer() => setSleepTimer(null);

  void cycleRepeatMode() {
    final nextMode = switch (_snapshot.repeatMode) {
      OxRepeatMode.off => OxRepeatMode.all,
      OxRepeatMode.all => OxRepeatMode.one,
      OxRepeatMode.one => OxRepeatMode.off,
    };
    _snapshot = _snapshot.copyWith(repeatMode: nextMode);
    _syncSystemMedia();
    notifyListeners();
    unawaited(_persistPositionNow());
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
    var changed = false;
    final updatedEntries = _snapshot.entries.map((entry) {
      if (entry.song.id == song.id) {
        changed = true;
        return entry.copyWith(song: updated);
      }
      return entry;
    }).toList();
    if (changed) {
      _snapshot = _snapshot.copyWith(
        entries: List<OxQueueEntry>.unmodifiable(updatedEntries),
      );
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
    final encodedQueue = jsonEncode({
      'entries': _snapshot.entries
          .map((e) => {'id': e.song.id, 'q': e.isUserQueued})
          .toList(),
      'originalIds': _originalQueue.map((s) => s.id).toList(),
      'currentIndex': _snapshot.currentIndex,
      'shuffle': _snapshot.shuffleEnabled,
      'repeat': _snapshot.repeatMode.name,
    });
    await profileDao.saveLastPlayed(
      song.id,
      _snapshot.position,
      contextId: _snapshot.contextId ?? '',
      contextTitle: _snapshot.contextTitle ?? '',
      queueJson: encodedQueue,
    );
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
    _sleepTimer?.cancel();
    _sleepTimer = null;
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
