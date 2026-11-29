import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/dominant_color.dart';
import '../engine/vibe_engine.dart';
import '../models/music_models.dart';
import '../services/music_apis.dart';
import '../services/native_audio_bridge.dart';
import '../services/seed_catalog.dart';
import '../services/storage_service.dart';
import 'app_providers.dart';
import 'library_provider.dart';

@immutable
class PlayerState {
  const PlayerState({
    required this.currentTrack,
    required this.activeTint,
    required this.queue,
    required this.queueIndex,
    required this.isPlaying,
    required this.currentTime,
    required this.duration,
    required this.shuffle,
    required this.repeatMode,
    required this.infiniteRadio,
    required this.sleepTimerMode,
    this.playbackNotice,
    this.toastMessage,
    this.lyrics,
    required this.isLoadingLyrics,
  });

  final Track? currentTrack;
  final TrackTintPalette activeTint;
  final List<Track> queue;
  final int queueIndex;
  final bool isPlaying;
  final double currentTime;
  final double duration;
  final bool shuffle;
  final RepeatMode repeatMode;
  final bool infiniteRadio;
  final SleepTimerMode sleepTimerMode;
  final String? playbackNotice;
  final String? toastMessage;
  final LyricsResult? lyrics;
  final bool isLoadingLyrics;

  Track? get upcomingTrack =>
      queueIndex >= 0 && queueIndex + 1 < queue.length ? queue[queueIndex + 1] : null;

  PlayerState copyWith({
    Track? currentTrack,
    bool clearCurrentTrack = false,
    TrackTintPalette? activeTint,
    List<Track>? queue,
    int? queueIndex,
    bool? isPlaying,
    double? currentTime,
    double? duration,
    bool? shuffle,
    RepeatMode? repeatMode,
    bool? infiniteRadio,
    SleepTimerMode? sleepTimerMode,
    String? playbackNotice,
    bool clearPlaybackNotice = false,
    String? toastMessage,
    bool clearToastMessage = false,
    LyricsResult? lyrics,
    bool clearLyrics = false,
    bool? isLoadingLyrics,
  }) {
    return PlayerState(
      currentTrack: clearCurrentTrack ? null : (currentTrack ?? this.currentTrack),
      activeTint: activeTint ?? this.activeTint,
      queue: queue ?? this.queue,
      queueIndex: queueIndex ?? this.queueIndex,
      isPlaying: isPlaying ?? this.isPlaying,
      currentTime: currentTime ?? this.currentTime,
      duration: duration ?? this.duration,
      shuffle: shuffle ?? this.shuffle,
      repeatMode: repeatMode ?? this.repeatMode,
      infiniteRadio: infiniteRadio ?? this.infiniteRadio,
      sleepTimerMode: sleepTimerMode ?? this.sleepTimerMode,
      playbackNotice: clearPlaybackNotice ? null : (playbackNotice ?? this.playbackNotice),
      toastMessage: clearToastMessage ? null : (toastMessage ?? this.toastMessage),
      lyrics: clearLyrics ? null : (lyrics ?? this.lyrics),
      isLoadingLyrics: isLoadingLyrics ?? this.isLoadingLyrics,
    );
  }
}

List<Track> shuffleUpcomingList(List<Track> items, [math.Random? rng]) {
  if (items.length <= 1) return List<Track>.from(items);
  final random = rng ?? math.Random();
  final copy = List<Track>.from(items);
  for (var i = copy.length - 1; i > 0; i--) {
    final j = random.nextInt(i + 1);
    final tmp = copy[i];
    copy[i] = copy[j];
    copy[j] = tmp;
  }
  var identical = true;
  for (var i = 0; i < copy.length; i++) {
    if (copy[i].id != items[i].id) {
      identical = false;
      break;
    }
  }
  if (identical && copy.length >= 2) {
    final tmp = copy[0];
    copy[0] = copy[1];
    copy[1] = tmp;
  }
  return copy;
}

class PlayerNotifier extends Notifier<PlayerState> {
  StorageService get _storage => ref.read(storageServiceProvider);
  NativeAudioBridge get _bridge => ref.read(nativeAudioBridgeProvider);
  MusicApiService get _api => ref.read(musicApiServiceProvider);

  StreamSubscription<NativeAudioEvent>? _eventSub;
  Timer? _toastTimer;
  Timer? _sleepTimer;

  bool _userInitiated = false;
  bool _isRadioSession = true;
  int _playRequestSeq = 0;
  int _lyricsRequestSeq = 0;
  int _tintRequestSeq = 0;
  String? _lastTopUpTrackId;
  DateTime _lastTopUpTs = DateTime.fromMillisecondsSinceEpoch(0);
  List<Track>? _unshuffledQueue;

  @override
  PlayerState build() {
    final saved = _storage.loadSavedQueue();
    final initialQueue = saved?.queue ?? seedTracks.take(4).toList();
    final initialIdx = saved?.queueIndex ?? 0;
    final initialTrack = initialQueue.isNotEmpty
        ? initialQueue[initialIdx.clamp(0, initialQueue.length - 1)]
        : null;

    _eventSub?.cancel();
    _eventSub = _bridge.events.listen(_handleNativeEvent);

    ref.listen<List<Track>>(
      libraryProvider.select((s) => s.catalog),
      (prev, next) => _maybePromoteSeedTrack(next),
    );

    ref.onDispose(() {
      _eventSub?.cancel();
      _toastTimer?.cancel();
      _sleepTimer?.cancel();
    });

    if (initialTrack != null) {
      Future.microtask(() {
        _refreshTint(initialTrack);
        _loadLyricsForTrack(initialTrack);
      });
    }

    return PlayerState(
      currentTrack: initialTrack,
      activeTint: getTrackFallbackTint(initialTrack),
      queue: initialQueue,
      queueIndex: initialIdx,
      isPlaying: false,
      currentTime: 0,
      duration: (initialTrack?.durationSec ?? 185).toDouble(),
      shuffle: false,
      repeatMode: RepeatMode.off,
      infiniteRadio: true,
      sleepTimerMode: SleepTimerMode.off,
      isLoadingLyrics: false,
    );
  }

  void _maybePromoteSeedTrack(List<Track> catalog) {
    if (_userInitiated || state.isPlaying) return;
    final curr = state.currentTrack;
    if (curr != null && curr.source != MusicProviderId.seed && curr.streamType != StreamType.none) {
      return;
    }
    final livePool = catalog
        .where((t) => t.source != MusicProviderId.seed && t.streamType != StreamType.none)
        .toList();
    if (livePool.isEmpty) return;

    final firstFull = livePool
            .where((t) => t.streamType == StreamType.full || t.streamType == StreamType.youtube)
            .firstOrNull ??
        livePool.first;
    final capped = livePool.take(42).toList();
    final idx = math.max(0, capped.indexWhere((t) => t.id == firstFull.id));
    state = state.copyWith(
      currentTrack: firstFull,
      duration: (firstFull.durationSec > 0 ? firstFull.durationSec : 180).toDouble(),
      queue: capped,
      queueIndex: idx,
    );
    _refreshTint(firstFull);
    _loadLyricsForTrack(firstFull);
    unawaited(_storage.saveQueueState(capped, idx));
  }

  void showToast(String message) {
    _toastTimer?.cancel();
    state = state.copyWith(toastMessage: message);
    _toastTimer = Timer(const Duration(milliseconds: 2600), () {
      state = state.copyWith(clearToastMessage: true);
    });
  }

  void clearToast() {
    _toastTimer?.cancel();
    state = state.copyWith(clearToastMessage: true);
  }

  void clearNotice() {
    state = state.copyWith(clearPlaybackNotice: true);
  }

  void _refreshTint(Track? track) {
    final seq = ++_tintRequestSeq;
    state = state.copyWith(activeTint: getTrackFallbackTint(track));
    if (track == null) return;
    unawaited(
      extractTrackTint(track).then((sampled) {
        if (seq == _tintRequestSeq) {
          state = state.copyWith(activeTint: sampled);
        }
      }),
    );
  }

  void _loadLyricsForTrack(Track? track) {
    final seq = ++_lyricsRequestSeq;
    if (track == null) {
      state = state.copyWith(clearLyrics: true, isLoadingLyrics: false);
      return;
    }
    state = state.copyWith(clearLyrics: true, isLoadingLyrics: true);
    unawaited(
      _api.fetchLyrics(track.artist, track.title).then((result) {
        if (seq == _lyricsRequestSeq) {
          state = state.copyWith(lyrics: result, isLoadingLyrics: false);
        }
      }),
    );
  }

  void _persistQueue() {
    unawaited(_storage.saveQueueState(state.queue, state.queueIndex));
    _syncNativeUpcomingQueue();
  }

  void _syncNativeUpcomingQueue() {
    final curr = state.currentTrack;
    if (!_bridge.isNativeAvailable || curr == null) return;
    unawaited(_bridge.setRepeatMode(state.repeatMode));
    if (state.repeatMode == RepeatMode.one || state.queue.length <= 1) {
      unawaited(_bridge.setUpcomingQueue(curr.id, const []));
      return;
    }
    final upcoming = <Track>[];
    for (var offset = 1; offset <= math.min(8, state.queue.length - 1); offset++) {
      final candidateIdx = state.queueIndex + offset;
      if (candidateIdx < state.queue.length) {
        upcoming.add(state.queue[candidateIdx]);
      } else if (state.repeatMode == RepeatMode.all) {
        final wrapped = candidateIdx % state.queue.length;
        if (wrapped != state.queueIndex) upcoming.add(state.queue[wrapped]);
      }
    }
    unawaited(_bridge.setUpcomingQueue(curr.id, upcoming));
  }

  void _handleNativeEvent(NativeAudioEvent event) {
    switch (event) {
      case PlaybackStateEvent(:final snapshot):
        final active = state.currentTrack;
        if (active == null || snapshot.trackId != active.id) return;
        final nextDur = snapshot.duration > 0 ? snapshot.duration : state.duration;
        final nextTime = nextDur > 0
            ? snapshot.currentTime.clamp(0.0, nextDur)
            : math.max(0.0, snapshot.currentTime);
        state = state.copyWith(
          isPlaying: snapshot.isPlaying,
          currentTime: nextTime,
          duration: nextDur,
        );
      case TrackAutoAdvancedEvent(:final trackId):
        final matchIdx = state.queue.indexWhere((t) => t.id == trackId);
        if (matchIdx >= 0) {
          final prev = state.currentTrack;
          if (prev != null) ref.read(libraryProvider.notifier).recordComplete(prev);
          final nextTrack = state.queue[matchIdx];
          ref.read(libraryProvider.notifier).recordPlay(nextTrack);
          state = state.copyWith(
            currentTrack: nextTrack,
            queueIndex: matchIdx,
            isPlaying: true,
            currentTime: 0,
            duration: (nextTrack.durationSec > 0 ? nextTrack.durationSec : 200).toDouble(),
          );
          _refreshTint(nextTrack);
          _loadLyricsForTrack(nextTrack);
          _persistQueue();
        }
      case PlaybackEndedEvent(:final trackId):
        final curr = state.currentTrack;
        if (curr != null && (trackId.isEmpty || curr.id == trackId)) {
          ref.read(libraryProvider.notifier).recordComplete(curr);
          unawaited(nextTrack(userSkipped: false));
        }
      case PlaybackErrorEvent(:final message):
        state = state.copyWith(isPlaying: false, playbackNotice: message);
      case MediaNextEvent():
        unawaited(nextTrack(userSkipped: true));
      case MediaPreviousEvent():
        unawaited(prevTrack());
    }
  }

  Future<Track> _loadAudioSource(Track track) async {
    _userInitiated = true;
    final reqId = ++_playRequestSeq;

    state = state.copyWith(
      clearPlaybackNotice: true,
      currentTrack: track,
      currentTime: 0,
      duration: (track.durationSec > 0 ? track.durationSec : 200).toDouble(),
      isPlaying: true,
    );
    _refreshTint(track);
    _loadLyricsForTrack(track);

    final playable = await _api.resolveFullSongTrack(track);
    if (reqId != _playRequestSeq) return playable;

    ref.read(libraryProvider.notifier).registerTracks([playable]);
    if (playable.youtubeVideoId == null && playable.audioUrl == null) {
      state = state.copyWith(
        currentTrack: playable,
        isPlaying: false,
        playbackNotice: 'No playable stream found for "${playable.title}".',
      );
      return playable;
    }

    try {
      final snap = await _bridge.playTrack(playable);
      if (reqId != _playRequestSeq) return playable;
      final nextDur = (snap != null && snap.duration > 0)
          ? snap.duration
          : (playable.durationSec > 0 ? playable.durationSec.toDouble() : state.duration);
      state = state.copyWith(
        currentTrack: playable,
        isPlaying: snap?.isPlaying ?? true,
        duration: nextDur,
      );
      _syncNativeUpcomingQueue();
    } catch (e) {
      if (reqId != _playRequestSeq) return playable;
      state = state.copyWith(
        isPlaying: false,
        playbackNotice: 'Could not start stream for "${playable.title}": $e',
      );
    }
    return playable;
  }

  void _appendSimilarRecommendations(Track seedTrack, {bool allowAppendOnTail = false}) {
    final mood = ref.read(libraryProvider).activeMood;
    unawaited(
      _api.fetchPersonalizedRecommendations(seedTrack, mood).then((fresh) {
        if (fresh.isEmpty) return;
        ref.read(libraryProvider.notifier).registerTracks(fresh);
        if (!allowAppendOnTail && state.currentTrack?.id != seedTrack.id) return;

        final existingIds = state.queue.map((t) => t.id).toSet();
        final remaining = math.max(0, state.queue.length - 1 - state.queueIndex);
        final desired = math.max(15, 45 - remaining);
        final additions = fresh.where((f) => !existingIds.contains(f.id)).take(desired).toList();
        if (additions.isEmpty) return;

        if (_unshuffledQueue != null) {
          final seen = _unshuffledQueue!.map((t) => t.id).toSet();
          _unshuffledQueue = [
            ..._unshuffledQueue!,
            ...additions.where((a) => !seen.contains(a.id)),
          ];
        }
        final ordered = state.shuffle ? shuffleUpcomingList(additions) : additions;
        final updated = [...state.queue, ...ordered];
        state = state.copyWith(queue: updated);
        _persistQueue();
      }),
    );
  }

  Future<void> playTrack(
    Track track, {
    List<Track>? contextTracks,
    bool appendSimilar = false,
  }) async {
    _userInitiated = true;
    final lib = ref.read(libraryProvider);
    final shouldAppend = appendSimilar || contextTracks == null || contextTracks.length <= 1;
    _isRadioSession = shouldAppend;

    final baseList = appendSimilar
        ? [track]
        : (contextTracks != null && contextTracks.isNotEmpty)
            ? contextTracks
            : buildTrackRadioQueue(track, lib.catalog, lib.tasteProfile, limit: 40);

    final foundIdx = baseList.indexWhere((t) => t.id == track.id);
    final rawQueue = foundIdx >= 0 ? baseList : [track, ...baseList];
    final nextIdx = foundIdx >= 0 ? foundIdx : 0;

    var nextQueue = rawQueue;
    if (state.shuffle && rawQueue.length - 1 - nextIdx > 1) {
      _unshuffledQueue = List<Track>.from(rawQueue);
      nextQueue = [
        ...rawQueue.take(nextIdx + 1),
        ...shuffleUpcomingList(rawQueue.skip(nextIdx + 1).toList()),
      ];
    } else {
      _unshuffledQueue = null;
    }

    state = state.copyWith(queue: nextQueue, queueIndex: nextIdx, currentTrack: track);
    ref.read(libraryProvider.notifier).recordPlay(track);
    unawaited(_storage.saveQueueState(nextQueue, nextIdx));

    final resolved = await _loadAudioSource(track);
    if (shouldAppend) {
      _appendSimilarRecommendations(resolved);
    }
  }

  Future<void> playQueueIndex(int index) async {
    _userInitiated = true;
    if (index < 0 || index >= state.queue.length) return;
    final target = state.queue[index];
    state = state.copyWith(queueIndex: index);
    ref.read(libraryProvider.notifier).recordPlay(target);
    unawaited(_storage.saveQueueState(state.queue, index));
    await _loadAudioSource(target);
  }

  void addToQueue(Track track) {
    _userInitiated = true;
    ref.read(libraryProvider.notifier).registerTracks([track]);
    if (state.queue.isEmpty || state.currentTrack == null) {
      final nextQ = [track];
      state = state.copyWith(
        queue: nextQ,
        queueIndex: 0,
        currentTrack: track,
        duration: (track.durationSec > 0 ? track.durationSec : 180).toDouble(),
      );
      _refreshTint(track);
      _loadLyricsForTrack(track);
    } else {
      state = state.copyWith(queue: [...state.queue, track]);
    }
    _persistQueue();
    showToast('Added "${track.title}" to queue');
  }

  void playNext(Track track) {
    _userInitiated = true;
    ref.read(libraryProvider.notifier).registerTracks([track]);
    if (state.queue.isEmpty || state.currentTrack == null) {
      final nextQ = [track];
      state = state.copyWith(
        queue: nextQ,
        queueIndex: 0,
        currentTrack: track,
        duration: (track.durationSec > 0 ? track.durationSec : 180).toDouble(),
      );
      _refreshTint(track);
      _loadLyricsForTrack(track);
    } else {
      final insertAt = math.min(state.queue.length, state.queueIndex + 1);
      final nextQ = [
        ...state.queue.take(insertAt),
        track,
        ...state.queue.skip(insertAt),
      ];
      state = state.copyWith(queue: nextQ);
    }
    _persistQueue();
    showToast('"${track.title}" will play next');
  }

  void removeFromQueue(int index) {
    _userInitiated = true;
    if (index < 0 || index >= state.queue.length) return;
    final removed = state.queue[index];
    final nextQ = [...state.queue]..removeAt(index);

    if (nextQ.isEmpty) {
      _playRequestSeq++;
      unawaited(_bridge.stop());
      state = state.copyWith(
        queue: const [],
        queueIndex: 0,
        clearCurrentTrack: true,
        isPlaying: false,
        currentTime: 0,
        duration: 0,
        clearLyrics: true,
      );
      unawaited(_storage.saveQueueState(const [], 0));
      showToast('Removed "${removed.title}" from queue');
      return;
    }

    if (index < state.queueIndex) {
      state = state.copyWith(queue: nextQ, queueIndex: state.queueIndex - 1);
      _persistQueue();
      showToast('Removed "${removed.title}" from queue');
      return;
    }

    if (index > state.queueIndex) {
      state = state.copyWith(queue: nextQ);
      _persistQueue();
      showToast('Removed "${removed.title}" from queue');
      return;
    }

    final nextIdx = math.min(index, nextQ.length - 1);
    final nextTarget = nextQ[nextIdx];
    final wasPlaying = state.isPlaying;
    state = state.copyWith(queue: nextQ, queueIndex: nextIdx);
    showToast('Removed "${removed.title}" from queue');

    if (wasPlaying) {
      ref.read(libraryProvider.notifier).recordPlay(nextTarget);
      unawaited(_loadAudioSource(nextTarget));
    } else {
      state = state.copyWith(
        currentTrack: nextTarget,
        currentTime: 0,
        duration: (nextTarget.durationSec > 0 ? nextTarget.durationSec : 180).toDouble(),
      );
      _refreshTint(nextTarget);
      _loadLyricsForTrack(nextTarget);
    }
    _persistQueue();
  }

  void moveQueueItem(int fromIndex, int toIndex) {
    final q = state.queue;
    if (fromIndex < 0 ||
        fromIndex >= q.length ||
        toIndex < 0 ||
        toIndex >= q.length ||
        fromIndex == toIndex) {
      return;
    }
    final copy = List<Track>.from(q);
    final moved = copy.removeAt(fromIndex);
    copy.insert(toIndex, moved);

    var nextIdx = state.queueIndex;
    if (fromIndex == state.queueIndex) {
      nextIdx = toIndex;
    } else if (fromIndex < state.queueIndex && toIndex >= state.queueIndex) {
      nextIdx -= 1;
    } else if (fromIndex > state.queueIndex && toIndex <= state.queueIndex) {
      nextIdx += 1;
    }
    state = state.copyWith(queue: copy, queueIndex: nextIdx);
    _persistQueue();
  }

  void clearUpcomingQueue() {
    _isRadioSession = false;
    final active = state.queueIndex >= 0 && state.queueIndex < state.queue.length
        ? state.queue[state.queueIndex]
        : state.currentTrack;
    final nextQ = active != null ? [active] : const <Track>[];
    state = state.copyWith(queue: nextQ, queueIndex: 0);
    _persistQueue();
    showToast('Cleared upcoming queue');
  }

  Future<void> startTrackRadio(Track seedTrack) async {
    _userInitiated = true;
    _isRadioSession = true;
    final lib = ref.read(libraryProvider);
    final initialQ = buildTrackRadioQueue(seedTrack, lib.catalog, lib.tasteProfile, limit: 40);
    state = state.copyWith(queue: initialQ, queueIndex: 0);
    ref.read(libraryProvider.notifier).recordPlay(seedTrack);
    showToast('Starting radio from "${seedTrack.title}"');
    await _loadAudioSource(seedTrack);

    final fresh = await _api.fetchPersonalizedRecommendations(seedTrack, lib.activeMood);
    ref.read(libraryProvider.notifier).registerTracks(fresh);
    final updatedLib = ref.read(libraryProvider);
    final enriched = buildTrackRadioQueue(
      seedTrack,
      [...fresh, ...updatedLib.catalog],
      updatedLib.tasteProfile,
      limit: 45,
    );
    state = state.copyWith(queue: enriched);
    _persistQueue();
  }

  void toggleShuffle() {
    final nextShuffled = !state.shuffle;
    final q = state.queue;
    final idx = state.queueIndex;
    if (q.length <= 1 || idx < 0 || idx >= q.length) {
      if (!nextShuffled) _unshuffledQueue = null;
      state = state.copyWith(shuffle: nextShuffled);
      return;
    }

    final prefix = q.take(idx + 1).toList();
    final upcoming = q.skip(idx + 1).toList();

    if (nextShuffled) {
      _unshuffledQueue = List<Track>.from(q);
      if (upcoming.length > 1) {
        final nextQ = [...prefix, ...shuffleUpcomingList(upcoming)];
        state = state.copyWith(shuffle: true, queue: nextQ);
        _persistQueue();
        showToast('Shuffle on — Up Next reordered');
        return;
      }
      state = state.copyWith(shuffle: true);
      return;
    }

    final saved = _unshuffledQueue;
    _unshuffledQueue = null;
    if (saved != null && upcoming.length > 1) {
      final rankById = <String, int>{};
      for (var i = 0; i < saved.length; i++) {
        rankById.putIfAbsent(saved[i].id, () => i);
      }
      final restoredUpcoming = List<Track>.from(upcoming)
        ..sort((a, b) => (rankById[a.id] ?? 999999).compareTo(rankById[b.id] ?? 999999));
      state = state.copyWith(shuffle: false, queue: [...prefix, ...restoredUpcoming]);
      _persistQueue();
      return;
    }

    state = state.copyWith(shuffle: false);
  }

  void cycleRepeatMode() {
    final next = switch (state.repeatMode) {
      RepeatMode.off => RepeatMode.all,
      RepeatMode.all => RepeatMode.one,
      RepeatMode.one => RepeatMode.off,
    };
    state = state.copyWith(repeatMode: next);
    unawaited(_bridge.setRepeatMode(next));
    _syncNativeUpcomingQueue();
  }

  void setInfiniteRadio(bool enabled) {
    state = state.copyWith(infiniteRadio: enabled);
  }

  void setSleepTimer(SleepTimerMode mode) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    state = state.copyWith(sleepTimerMode: mode);
    if (mode == SleepTimerMode.off) {
      showToast('Sleep timer turned off');
      return;
    }
    showToast('Sleep timer set for ${mode.minutes} minutes');
    _sleepTimer = Timer(Duration(minutes: mode.minutes), () {
      _sleepTimer = null;
      unawaited(_bridge.pause());
      state = state.copyWith(sleepTimerMode: SleepTimerMode.off, isPlaying: false);
      showToast('Sleep timer finished — playback paused');
    });
  }

  void seekTo(double seconds) {
    if (!seconds.isFinite || !state.duration.isFinite || state.duration <= 0) return;
    final bounded = seconds.clamp(0.0, state.duration);
    state = state.copyWith(currentTime: bounded);
    unawaited(_bridge.seekTo(bounded));
  }

  Future<void> togglePlay() async {
    if (state.currentTrack == null) return;
    if (state.isPlaying) {
      await _bridge.pause();
      state = state.copyWith(isPlaying: false);
    } else {
      await _bridge.resume();
      state = state.copyWith(isPlaying: true);
    }
  }

  Future<void> nextTrack({bool userSkipped = false}) async {
    final active = state.currentTrack;
    if (userSkipped && active != null) {
      ref.read(libraryProvider.notifier).recordSkip(active);
    }

    if (!userSkipped && state.repeatMode == RepeatMode.one && active != null) {
      seekTo(0);
      await _bridge.resume();
      state = state.copyWith(isPlaying: true);
      return;
    }

    if (state.queue.isEmpty) return;

    var nextIdx = state.queueIndex + 1;
    var workingQueue = state.queue;

    if (nextIdx >= workingQueue.length) {
      if (state.repeatMode == RepeatMode.all) {
        nextIdx = 0;
        if (state.shuffle && workingQueue.length > 1) {
          workingQueue = shuffleUpcomingList(workingQueue);
          state = state.copyWith(queue: workingQueue);
        }
      } else if (state.infiniteRadio) {
        final lib = ref.read(libraryProvider);
        final existing = workingQueue.map((t) => t.id).toSet();
        final extra = rankRecommendations(
          lib.catalog,
          lib.tasteProfile,
          limit: 25,
          maxPerArtist: 3,
          excludeIds: existing,
          seedTrack: active,
        ).map((s) => s.track).toList();
        if (extra.isNotEmpty) {
          workingQueue = [...workingQueue, ...extra];
          state = state.copyWith(queue: workingQueue);
        } else {
          nextIdx = 0;
        }
      } else if (!userSkipped) {
        state = state.copyWith(isPlaying: false);
        return;
      } else {
        nextIdx = 0;
      }
    }

    final finalIdx = nextIdx < workingQueue.length ? nextIdx : 0;
    final target = workingQueue[finalIdx];
    state = state.copyWith(queueIndex: finalIdx);
    ref.read(libraryProvider.notifier).recordPlay(target);
    unawaited(_storage.saveQueueState(workingQueue, finalIdx));
    final resolved = await _loadAudioSource(target);

    final remaining = workingQueue.length - 1 - finalIdx;
    final now = DateTime.now();
    if (state.infiniteRadio &&
        _isRadioSession &&
        state.repeatMode == RepeatMode.off &&
        remaining < 8 &&
        (_lastTopUpTrackId != resolved.id || now.difference(_lastTopUpTs).inSeconds > 8)) {
      _lastTopUpTrackId = resolved.id;
      _lastTopUpTs = now;
      _appendSimilarRecommendations(resolved, allowAppendOnTail: true);
    }
  }

  Future<void> prevTrack() async {
    if (state.currentTime > 3) {
      seekTo(0);
      return;
    }
    if (state.queue.isEmpty) return;
    final prevIdx = state.queueIndex > 0 ? state.queueIndex - 1 : state.queue.length - 1;
    final target = state.queue[prevIdx];
    state = state.copyWith(queueIndex: prevIdx);
    ref.read(libraryProvider.notifier).recordPlay(target);
    unawaited(_storage.saveQueueState(state.queue, prevIdx));
    await _loadAudioSource(target);
  }
}

final playerProvider = NotifierProvider<PlayerNotifier, PlayerState>(PlayerNotifier.new);
