import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/dominant_color.dart';
import '../core/format_utils.dart';
import '../engine/vibe_engine.dart';
import '../models/music_models.dart';
import '../services/history_storage.dart';
import '../services/local_track_matcher.dart';
import '../services/music_apis.dart';
import '../services/native_audio_bridge.dart';
import '../services/storage_service.dart';
import 'app_providers.dart';
import 'library_provider.dart';
import 'settings_provider.dart';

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
    this.autoplayTrackIds = const {},
    this.activeAudioRoute = AudioOutputRoute.speaker,
    this.activePlaylistContextId,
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
  final Set<String> autoplayTrackIds;
  final AudioOutputRoute activeAudioRoute;
  final String? activePlaylistContextId;
  final String? playbackNotice;
  final String? toastMessage;
  final LyricsResult? lyrics;
  final bool isLoadingLyrics;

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
    Set<String>? autoplayTrackIds,
    AudioOutputRoute? activeAudioRoute,
    String? activePlaylistContextId,
    bool clearPlaylistContext = false,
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
      autoplayTrackIds: autoplayTrackIds ?? this.autoplayTrackIds,
      activeAudioRoute: activeAudioRoute ?? this.activeAudioRoute,
      activePlaylistContextId: clearPlaylistContext
          ? null
          : (activePlaylistContextId ?? this.activePlaylistContextId),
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
  HistoryStorage get _history => ref.read(historyStorageProvider);

  StreamSubscription<NativeAudioEvent>? _eventSub;
  Timer? _toastTimer;
  Timer? _sleepTimer;

  bool _userInitiated = false;
  Future<List<Track>>? _inFlightTailExtend;
  String? _inFlightTailSeedKey;
  int _tailExtendSeq = 0;
  int _playRequestSeq = 0;
  int _lyricsRequestSeq = 0;
  int _tintRequestSeq = 0;
  String? _lastTopUpTrackId;
  DateTime _lastTopUpTs = DateTime.fromMillisecondsSinceEpoch(0);
  Track? _sessionSeedTrack;
  List<Track>? _unshuffledQueue;

  // History & RL 30s feedback tracking
  final Stopwatch _listenStopwatch = Stopwatch();
  double _maxObservedPositionSec = 0.0;
  bool _disposed = false;
  String? _trimAutoSkippedTrackId;
  late final String _queueSessionId = 'q-${DateTime.now().millisecondsSinceEpoch}';

  int get _tailExtendThreshold =>
      (state.activePlaylistContextId != null || state.autoplayTrackIds.isEmpty) ? 1 : 8;

  Track? get _effectiveSeedTrack => _sessionSeedTrack ?? state.queue.firstOrNull ?? state.currentTrack;

  Track? get _tailSeedTrack => state.activePlaylistContextId != null
      ? (state.currentTrack ?? _effectiveSeedTrack)
      : _effectiveSeedTrack;

  @override
  PlayerState build() {
    final initialSettings = ref.read(settingsProvider);

    final saved = _storage.loadSavedQueue();
    final initialQueue = saved?.queue ?? const <Track>[];
    final initialIdx = initialQueue.isNotEmpty
        ? (saved?.queueIndex ?? 0).clamp(0, initialQueue.length - 1)
        : 0;
    final initialTrack = initialQueue.isNotEmpty ? initialQueue[initialIdx] : null;
    _sessionSeedTrack = initialTrack ?? initialQueue.firstOrNull;

    _eventSub?.cancel();
    _eventSub = _bridge.events.listen(_handleNativeEvent);

    ref.listen<List<Track>>(
      libraryProvider.select((s) => s.catalog),
      (prev, next) => _maybePromoteSeedTrack(next),
    );
    ref.listen<bool>(
      settingsProvider.select((s) => s.autoplayEnabled),
      (prev, next) {
        if (prev != next && state.infiniteRadio != next) {
          state = state.copyWith(infiniteRadio: next);
        }
      },
    );
    ref.listen<PlayerSettings>(
      settingsProvider,
      (prev, next) {
        if (prev?.trackAudioPresets != next.trackAudioPresets ||
            prev?.playlistAudioPresets != next.playlistAudioPresets ||
            prev?.smartCrossfade != next.smartCrossfade ||
            prev?.autoSwitchDeviceProfile != next.autoSwitchDeviceProfile ||
            prev?.deviceProfiles != next.deviceProfiles) {
          _syncEffectiveAudioConfig(state.currentTrack);
        }
      },
    );

    Future.microtask(() async {
      if (_disposed) return;
      final route = await _bridge.getAudioRoute();
      if (!_disposed && route != state.activeAudioRoute) {
        state = state.copyWith(activeAudioRoute: route);
        _syncEffectiveAudioConfig(state.currentTrack);
      }
    });

    ref.onDispose(() {
      _disposed = true;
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
      infiniteRadio: initialSettings.autoplayEnabled,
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
    _sessionSeedTrack = firstFull;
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
    if (track == null || !ref.read(settingsProvider).dynamicAlbumTint) return;
    unawaited(
      extractTrackTint(track).then((sampled) {
        if (seq == _tintRequestSeq) {
          state = state.copyWith(activeTint: sampled);
        }
      }),
    );
  }

  Future<void> loadLyricsForCurrentTrack({bool force = false}) {
    return _loadLyricsForTrack(state.currentTrack, force: force);
  }

  Future<void> _loadLyricsForTrack(Track? track, {bool force = false}) async {
    final seq = ++_lyricsRequestSeq;
    if (track == null) {
      state = state.copyWith(clearLyrics: true, isLoadingLyrics: false);
      return;
    }
    final autoLoad = ref.read(settingsProvider).lyricsAutoLoad;
    if (!force && !autoLoad) {
      state = state.copyWith(clearLyrics: true, isLoadingLyrics: false);
      return;
    }
    state = state.copyWith(clearLyrics: true, isLoadingLyrics: true);
    final result = await _api.fetchLyrics(track.artist, track.title);
    if (seq == _lyricsRequestSeq) {
      state = state.copyWith(lyrics: result, isLoadingLyrics: false);
    }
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

  int _computeSmartCrossfade(int baseSec, Track? track) {
    if (baseSec <= 0 || track == null) return baseSec;
    final tags = normalizeText('${track.genres.join(' ')} ${track.moods.join(' ')}');
    var scale = 1.0;
    if (tags.contains('workout') || tags.contains('edm') || tags.contains('dance') || tags.contains('hip-hop')) {
      scale = 0.78;
    } else if (tags.contains('chill') || tags.contains('ambient') || tags.contains('sleep') || tags.contains('lofi')) {
      scale = 1.2;
    }
    return (baseSec * scale).round().clamp(1, 12);
  }

  void _syncEffectiveAudioConfig(Track? track) {
    if (_disposed) return;
    final settings = ref.read(settingsProvider);
    final routeProfile = settings.autoSwitchDeviceProfile
        ? settings.deviceProfiles[state.activeAudioRoute.name]
        : null;
    final pinnedPreset = (track != null ? settings.trackAudioPresets[track.id] : null) ??
        (state.activePlaylistContextId != null
            ? settings.playlistAudioPresets[state.activePlaylistContextId!]
            : null);

    var speed = settings.playbackSpeed;
    var pitch = settings.pitchRatio;
    var bassBoost = routeProfile?.bassBoostStrength ?? settings.bassBoostStrength;
    var reverb = routeProfile?.reverbPreset ?? settings.reverbPreset;
    var crossfade = routeProfile?.crossfadeSec ?? settings.crossfadeSec;
    final loudness = routeProfile?.loudnessNormalization ?? settings.loudnessNormalization;

    if (pinnedPreset != null) {
      speed = pinnedPreset.speed;
      pitch = math.pow(2.0, pinnedPreset.pitchSemitones / 12.0).toDouble();
      bassBoost = pinnedPreset.bassBoostStrength;
      reverb = pinnedPreset.reverbPreset;
    } else if (routeProfile != null && routeProfile.preset != AudioEffectPreset.original) {
      speed = routeProfile.preset.speed;
      pitch = math.pow(2.0, routeProfile.preset.pitchSemitones / 12.0).toDouble();
      bassBoost = routeProfile.bassBoostStrength > 0
          ? routeProfile.bassBoostStrength
          : routeProfile.preset.bassBoostStrength;
      reverb = routeProfile.reverbPreset > 0
          ? routeProfile.reverbPreset
          : routeProfile.preset.reverbPreset;
    }

    if (settings.smartCrossfade) {
      crossfade = _computeSmartCrossfade(crossfade, track);
    }

    unawaited(
      _bridge.configureAudioEngine(
        crossfadeSec: crossfade,
        gapless: settings.gapless,
        skipSilence: settings.skipSilence,
        loudnessNormalization: loudness,
        audioQuality: settings.audioQuality,
        playbackSpeed: speed,
        pitch: pitch,
        contentCountry: settings.contentCountry,
        bassBoostStrength: bassBoost,
        reverbPreset: reverb,
      ),
    );
  }

  void _handleNativeEvent(NativeAudioEvent event) {
    if (_disposed) return;
    switch (event) {
      case PlaybackStateEvent(:final snapshot):
        final active = state.currentTrack;
        if (active == null || snapshot.trackId != active.id) return;
        final nextDur = snapshot.duration > 0 ? snapshot.duration : state.duration;
        final nextTime = nextDur > 0
            ? snapshot.currentTime.clamp(0.0, nextDur)
            : math.max(0.0, snapshot.currentTime);
        if (nextTime > _maxObservedPositionSec) {
          _maxObservedPositionSec = nextTime;
        }
        state = state.copyWith(
          isPlaying: snapshot.isPlaying,
          currentTime: nextTime,
          duration: nextDur,
        );
        final trim = ref.read(settingsProvider).trackTrims[active.id];
        if (trim != null &&
            trim.endSec > trim.startSec + 2.0 &&
            nextTime >= trim.endSec &&
            _trimAutoSkippedTrackId != active.id) {
          _trimAutoSkippedTrackId = active.id;
          unawaited(nextTrack(userSkipped: false));
        }
      case TrackAutoAdvancedEvent(:final trackId):
        var matchIdx = state.queue.indexWhere(
          (t) => t.id == trackId,
          math.max(0, state.queueIndex + 1),
        );
        if (matchIdx < 0 && state.repeatMode == RepeatMode.all) {
          matchIdx = state.queue.indexWhere((t) => t.id == trackId);
        }
        if (matchIdx < 0) {
          if (state.currentTrack?.id != trackId) {
            if (state.queue.isNotEmpty) {
              final safeIdx = state.queueIndex.clamp(0, state.queue.length - 1);
              final expected = state.queue[safeIdx];
              if (state.isPlaying) {
                unawaited(_loadAudioSource(expected));
              } else {
                _syncNativeUpcomingQueue();
              }
            } else {
              unawaited(_bridge.stop());
            }
          }
          return;
        }
        if (state.currentTrack?.id == trackId && matchIdx == state.queueIndex) {
          return;
        }
        final prev = state.currentTrack;
        if (prev != null) {
          _apply30SecondRule(prev, explicitlySkipped: false, completed: true);
          unawaited(_logHistoryIfEligible(prev));
        }
        _stopListenTracking();
        final nextTrack = state.queue[matchIdx];
        ref.read(libraryProvider.notifier).recordPlay(nextTrack);
        _startListenTracking(nextTrack);
        _trimAutoSkippedTrackId = null;
        state = state.copyWith(
          currentTrack: nextTrack,
          queueIndex: matchIdx,
          isPlaying: true,
          currentTime: 0,
          duration: (nextTrack.durationSec > 0 ? nextTrack.durationSec : 200).toDouble(),
        );
        _refreshTint(nextTrack);
        _loadLyricsForTrack(nextTrack);
        _syncEffectiveAudioConfig(nextTrack);
        final nextTrim = ref.read(settingsProvider).trackTrims[nextTrack.id];
        final nextDur = (nextTrack.durationSec > 0 ? nextTrack.durationSec : 200).toDouble();
        if (nextTrim != null && nextTrim.startSec > 0.2 && nextTrim.startSec < nextDur - 1.0) {
          seekTo(nextTrim.startSec);
        }
        _persistQueue();

        final remaining = state.queue.length - 1 - matchIdx;
        if (state.infiniteRadio && state.repeatMode == RepeatMode.off && remaining <= _tailExtendThreshold) {
          final seed = _tailSeedTrack;
          if (seed != null) {
            unawaited(_extendQueueNearEnd(seed));
          }
        }
      case PlaybackEndedEvent(:final trackId):
        final curr = state.currentTrack;
        if (curr != null && (trackId.isEmpty || curr.id == trackId)) {
          _apply30SecondRule(curr, explicitlySkipped: false, completed: true);
          unawaited(_logHistoryIfEligible(curr));
          _stopListenTracking();
          unawaited(nextTrack(userSkipped: false));
        }
      case PlaybackErrorEvent(:final message):
        state = state.copyWith(isPlaying: false, playbackNotice: message);
      case MediaNextEvent():
        unawaited(nextTrack(userSkipped: true));
      case MediaPreviousEvent():
        unawaited(prevTrack());
      case AudioRouteChangedEvent(:final route):
        if (state.activeAudioRoute != route) {
          state = state.copyWith(activeAudioRoute: route);
          _syncEffectiveAudioConfig(state.currentTrack);
          final settings = ref.read(settingsProvider);
          if (settings.autoSwitchDeviceProfile &&
              settings.deviceProfiles.containsKey(route.name)) {
            showToast('Applied ${route.label} audio profile');
          }
        }
    }
  }

  Future<Track> _loadAudioSource(Track track, {Track? previousTrack}) async {
    _userInitiated = true;
    final reqId = ++_playRequestSeq;
    _trimAutoSkippedTrackId = null;

    final prev = previousTrack ?? state.currentTrack;
    if (prev != null && prev.id != track.id) {
      unawaited(_logHistoryIfEligible(prev));
    }

    state = state.copyWith(
      clearPlaybackNotice: true,
      currentTrack: track,
      currentTime: 0,
      duration: (track.durationSec > 0 ? track.durationSec : 200).toDouble(),
      isPlaying: true,
    );
    _refreshTint(track);
    _loadLyricsForTrack(track);
    _startListenTracking(track);
    _syncEffectiveAudioConfig(track);

    final settingsSnapshot = ref.read(settingsProvider);
    final localTracksSnapshot = ref.read(libraryProvider).localTracks;
    final matchedLocal = settingsSnapshot.preferLocalFiles
        ? LocalTrackMatcher.findBestLocalMatch(track, localTracksSnapshot)
        : null;
    final playable = matchedLocal != null
        ? matchedLocal.copyWith(
            artworkUrl: matchedLocal.artworkUrl.isNotEmpty
                ? matchedLocal.artworkUrl
                : track.artworkUrl,
            genres: track.genres.isNotEmpty ? track.genres : matchedLocal.genres,
            moods: track.moods.isNotEmpty ? track.moods : matchedLocal.moods,
          )
        : await _api.resolveFullSongTrack(track);
    if (_disposed || reqId != _playRequestSeq) return playable;

    ref.read(libraryProvider.notifier).registerTracks([playable]);
    if (playable.youtubeVideoId == null && playable.audioUrl == null) {
      unawaited(_bridge.stop());
      var syncedQueue = state.queue;
      final qIdx = state.queueIndex;
      if (qIdx >= 0 &&
          qIdx < syncedQueue.length &&
          (syncedQueue[qIdx].id == track.id || syncedQueue[qIdx].id == playable.id)) {
        syncedQueue = [...syncedQueue];
        syncedQueue[qIdx] = playable;
      }
      state = state.copyWith(
        queue: syncedQueue,
        currentTrack: playable,
        isPlaying: false,
        playbackNotice: 'No playable stream found for "${playable.title}".',
      );
      return playable;
    }

    try {
      final snap = await _bridge.playTrack(playable);
      if (_disposed || reqId != _playRequestSeq) return playable;
      final nextDur = (snap != null && snap.duration > 0)
          ? snap.duration
          : (playable.durationSec > 0 ? playable.durationSec.toDouble() : state.duration);
      var syncedQueue = state.queue;
      final qIdx = state.queueIndex;
      if (qIdx >= 0 &&
          qIdx < syncedQueue.length &&
          (syncedQueue[qIdx].id == track.id || syncedQueue[qIdx].id == playable.id)) {
        syncedQueue = [...syncedQueue];
        syncedQueue[qIdx] = playable;
      }
      state = state.copyWith(
        queue: syncedQueue,
        currentTrack: playable,
        isPlaying: snap?.isPlaying ?? true,
        duration: nextDur,
      );
      final trim = ref.read(settingsProvider).trackTrims[playable.id];
      if (trim != null && trim.startSec > 0.2 && (nextDur <= 0 || trim.startSec < nextDur - 1.0)) {
        seekTo(trim.startSec);
      }
      _syncNativeUpcomingQueue();
    } catch (e) {
      if (_disposed || reqId != _playRequestSeq) return playable;
      unawaited(_bridge.stop());
      state = state.copyWith(
        isPlaying: false,
        playbackNotice: 'Could not start stream for "${playable.title}": $e',
      );
    }
    return playable;
  }

  Future<List<Track>> _extendQueueNearEnd(
    Track seedTrack, {
    bool forceNow = false,
  }) async {
    final seedKey = '${seedTrack.id}:$_playRequestSeq';
    final activeExtend = _inFlightTailExtend;
    if (activeExtend != null) {
      if (!forceNow || _inFlightTailSeedKey == seedKey) {
        return forceNow ? activeExtend : const [];
      }
    }
    final now = DateTime.now();
    if (!forceNow &&
        _lastTopUpTrackId == seedTrack.id &&
        now.difference(_lastTopUpTs).inSeconds < 6) {
      return const [];
    }

    _lastTopUpTrackId = seedTrack.id;
    _lastTopUpTs = now;
    _inFlightTailSeedKey = seedKey;
    final extendSeq = ++_tailExtendSeq;
    final future = _runTailExtend(seedTrack, forceNow: forceNow, extendSeq: extendSeq);
    _inFlightTailExtend = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightTailExtend, future)) {
        _inFlightTailExtend = null;
        _inFlightTailSeedKey = null;
      }
    }
  }

  Future<List<Track>> _runTailExtend(
    Track seedTrack, {
    required bool forceNow,
    required int extendSeq,
  }) async {
    final startSeq = _playRequestSeq;

    final lib = ref.read(libraryProvider);
      final settings = ref.read(settingsProvider);
      final hideExplicit = settings.hideExplicit;
      final allowSeedProvider = seedTrack.source == MusicProviderId.seed;
      final existingIds = state.queue.map((t) => t.id).toSet();

      bool isEligible(Track t) =>
          !existingIds.contains(t.id) &&
          (!hideExplicit || !t.explicit) &&
          !isTrackBlocked(t, lib.tasteProfile) &&
          (!settings.studioAudioOnly || isStudioAudioTrack(t)) &&
          (allowSeedProvider || t.source != MusicProviderId.seed);

      var fresh = await _api.fetchPersonalizedRecommendations(seedTrack, lib.activeMood);
      if (_disposed || startSeq != _playRequestSeq || extendSeq != _tailExtendSeq) return const [];
      if (fresh.isNotEmpty) {
        ref.read(libraryProvider.notifier).registerTracks(fresh);
      }

      final eligibleFresh = fresh.where(isEligible).toList();
      final similarFirst = eligibleFresh
          .where((t) =>
              t.source == MusicProviderId.youtube || isTrackSimilarToSeed(t, seedTrack))
          .toList();
      final otherEligible = eligibleFresh
          .where((t) =>
              t.source != MusicProviderId.youtube && !isTrackSimilarToSeed(t, seedTrack))
          .toList();
      var candidates = [...similarFirst, ...otherEligible];

      // Strictly only pull cached catalog tracks when remote recommendations are sparse
      // so unrelated/cached library songs don't override YouTube Music Up Next.
      final needsCatalogFallback =
          _bridge.isNativeAvailable ? candidates.length < 4 : candidates.length < 8;
      if (needsCatalogFallback) {
        final updatedLib = ref.read(libraryProvider);
        final catalogPool = updatedLib.catalog
            .where((t) =>
                (!hideExplicit || !t.explicit) &&
                !isTrackBlocked(t, updatedLib.tasteProfile) &&
                (allowSeedProvider || t.source != MusicProviderId.seed) &&
                isTrackSimilarToSeed(t, seedTrack))
            .toList();
        final rankedCatalog = rankRecommendations(
          catalogPool,
          updatedLib.tasteProfile,
          limit: 25,
          maxPerArtist: 3,
          excludeIds: existingIds,
          seedTrack: seedTrack,
          requireSeedSimilarity: true,
          studioAudioOnly: settings.studioAudioOnly,
          energyBias: settings.autoplayEnergyBias,
        ).map((s) => s.track).toList();

        final seen = candidates.map((t) => t.id).toSet();
        for (final t in rankedCatalog) {
          if (seen.add(t.id)) {
            candidates.add(t);
          }
        }
      }

      // If the original seed track's direct neighborhood is already queued after
      // long playback, rotate the anchor to the active/tail track to keep the
      // queue genuinely endless while staying inside the same musical chain.
      if (candidates.isEmpty) {
        final chainAnchor = [
          if (state.currentTrack != null) state.currentTrack!,
          ...state.queue.reversed,
        ]
            .where((t) =>
                t.id != seedTrack.id &&
                (allowSeedProvider || t.source != MusicProviderId.seed))
            .firstOrNull;
        if (chainAnchor != null) {
          final chainedFresh =
              await _api.fetchPersonalizedRecommendations(chainAnchor, lib.activeMood);
          if (_disposed || startSeq != _playRequestSeq || extendSeq != _tailExtendSeq) return const [];
          if (chainedFresh.isNotEmpty) {
            ref.read(libraryProvider.notifier).registerTracks(chainedFresh);
            candidates = chainedFresh.where(isEligible).toList();
            if (candidates.isNotEmpty) {
              _sessionSeedTrack = chainAnchor;
            }
          }
        }
      }

      if (candidates.isEmpty && forceNow) {
        final primaryArtist = splitArtistNames(seedTrack.artist).firstOrNull ?? seedTrack.artist;
        final fallbackSearch = await _api.searchAllMusic(primaryArtist);
        if (_disposed || startSeq != _playRequestSeq || extendSeq != _tailExtendSeq) return const [];
        if (fallbackSearch.isNotEmpty) {
          ref.read(libraryProvider.notifier).registerTracks(fallbackSearch);
          candidates = fallbackSearch.where(isEligible).toList();
        }
      }

      final currentExisting = state.queue.map((t) => t.id).toSet();
      final remaining = math.max(0, state.queue.length - 1 - state.queueIndex);
      final desired = math.max(20, 35 - remaining);
      final additions = candidates
          .where((t) =>
              !currentExisting.contains(t.id) &&
              (!hideExplicit || !t.explicit) &&
              (allowSeedProvider || t.source != MusicProviderId.seed))
          .take(desired)
          .toList();
      if (additions.isEmpty) return const [];

      if (_unshuffledQueue != null) {
        final seen = _unshuffledQueue!.map((t) => t.id).toSet();
        _unshuffledQueue = [
          ..._unshuffledQueue!,
          ...additions.where((a) => !seen.contains(a.id)),
        ];
      }
      final ordered = state.shuffle ? shuffleUpcomingList(additions) : additions;
      var baseQueue = state.queue;
      var nextIdx = state.queueIndex;
      // Rolling Window drop: trim far-past played tracks (> 12 behind head) while keeping recent back history
      if (nextIdx > 12) {
        final dropCount = nextIdx - 8;
        baseQueue = baseQueue.sublist(dropCount);
        nextIdx -= dropCount;
      }
      if (startSeq != _playRequestSeq || extendSeq != _tailExtendSeq) return const [];
      final updated = [...baseQueue, ...ordered];
      final retainedIds = updated.map((t) => t.id).toSet();
      final nextAutoplayIds = <String>{
        ...state.autoplayTrackIds.where(retainedIds.contains),
        for (final t in ordered) t.id,
      };
      state = state.copyWith(
        queue: updated,
        queueIndex: nextIdx,
        autoplayTrackIds: nextAutoplayIds,
      );
      _persistQueue();
      return ordered;
  }

  Future<void> playTrack(
    Track track, {
    List<Track>? contextTracks,
    bool appendSimilar = false,
    String? playlistId,
  }) async {
    _userInitiated = true;
    _sessionSeedTrack = track;
    final lib = ref.read(libraryProvider);
    final settings = ref.read(settingsProvider);
    final hideExplicit = settings.hideExplicit;
    final shouldAppend = appendSimilar || contextTracks == null || contextTracks.length <= 1;

    final radioPool = hideExplicit
        ? lib.catalog.where((t) => !t.explicit || t.id == track.id).toList()
        : lib.catalog;
    final baseList = appendSimilar
        ? [track]
        : (contextTracks != null && contextTracks.isNotEmpty)
            ? contextTracks
            : (_bridge.isNativeAvailable && track.source != MusicProviderId.local)
                ? [track]
                : buildTrackRadioQueue(
                    track,
                    radioPool,
                    lib.tasteProfile,
                    limit: 40,
                    studioAudioOnly: settings.studioAudioOnly,
                    energyBias: settings.autoplayEnergyBias,
                  );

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

    final previousTrack = state.currentTrack;
    final nextAutoplayIds = <String>{
      if (contextTracks == null || contextTracks.isEmpty)
        for (final t in nextQueue.skip(nextIdx + 1)) t.id,
    };
    state = state.copyWith(
      queue: nextQueue,
      queueIndex: nextIdx,
      currentTrack: track,
      autoplayTrackIds: nextAutoplayIds,
      activePlaylistContextId: playlistId,
      clearPlaylistContext: playlistId == null,
    );
    ref.read(libraryProvider.notifier).recordPlay(track);
    unawaited(_storage.saveQueueState(nextQueue, nextIdx));

    final seq = _playRequestSeq;
    final resolved = await _loadAudioSource(track, previousTrack: previousTrack);
    if (_disposed || seq + 1 < _playRequestSeq) return;
    _sessionSeedTrack = resolved;
    if (shouldAppend && state.infiniteRadio) {
      unawaited(_extendQueueNearEnd(resolved, forceNow: true));
    }
  }

  Future<void> playQueueIndex(int index) async {
    _userInitiated = true;
    if (index < 0 || index >= state.queue.length) return;
    final target = state.queue[index];
    final previousTrack = state.currentTrack;
    _sessionSeedTrack ??= state.queue.firstOrNull ?? target;
    state = state.copyWith(queueIndex: index, currentTrack: target);
    ref.read(libraryProvider.notifier).recordPlay(target);
    unawaited(_storage.saveQueueState(state.queue, index));
    final reqSeq = _playRequestSeq;
    await _loadAudioSource(target, previousTrack: previousTrack);
    if (_disposed || reqSeq + 1 < _playRequestSeq) return;

    final remaining = state.queue.length - 1 - index;
    if (state.infiniteRadio && state.repeatMode == RepeatMode.off && remaining <= _tailExtendThreshold) {
      final seed = _tailSeedTrack;
      if (seed != null) {
        unawaited(_extendQueueNearEnd(seed));
      }
    }
  }

  void _initSingleTrackQueue(Track track, Set<String> autoplayIds) {
    _sessionSeedTrack = track;
    final nextQ = [track];
    state = state.copyWith(
      queue: nextQ,
      queueIndex: 0,
      currentTrack: track,
      autoplayTrackIds: autoplayIds,
      duration: (track.durationSec > 0 ? track.durationSec : 180).toDouble(),
    );
    _refreshTint(track);
    _loadLyricsForTrack(track);
  }

  /// Removes any duplicate upcoming Autoplay occurrence when a track is explicitly queued.
  List<Track> _stripUpcomingAutoplayDuplicate(String trackId) {
    final q = state.queue;
    final headEnd = math.min(q.length, state.queueIndex + 1);
    final stripped = <Track>[...q.take(headEnd)];
    for (var i = headEnd; i < q.length; i++) {
      final item = q[i];
      if (item.id == trackId && state.autoplayTrackIds.contains(trackId)) {
        continue;
      }
      stripped.add(item);
    }
    return stripped;
  }

  void addToQueue(Track track) {
    _userInitiated = true;
    ref.read(libraryProvider.notifier).registerTracks([track]);
    final updatedAutoplay = <String>{...state.autoplayTrackIds}..remove(track.id);
    if (state.queue.isEmpty || state.currentTrack == null) {
      _initSingleTrackQueue(track, updatedAutoplay);
    } else {
      final baseQ = _stripUpcomingAutoplayDuplicate(track.id);
      final firstAutoplayIdx = baseQ.indexWhere(
        (t) => updatedAutoplay.contains(t.id),
        state.queueIndex + 1,
      );
      final insertIdx = firstAutoplayIdx >= 0 ? firstAutoplayIdx : baseQ.length;
      final nextQ = [
        ...baseQ.take(insertIdx),
        track,
        ...baseQ.skip(insertIdx),
      ];
      state = state.copyWith(queue: nextQ, autoplayTrackIds: updatedAutoplay);
    }
    _persistQueue();
    showToast('Added "${track.title}" to queue');
  }

  void playNext(Track track) {
    _userInitiated = true;
    ref.read(libraryProvider.notifier).registerTracks([track]);
    final updatedAutoplay = <String>{...state.autoplayTrackIds}..remove(track.id);
    if (state.queue.isEmpty || state.currentTrack == null) {
      _initSingleTrackQueue(track, updatedAutoplay);
    } else {
      final baseQ = _stripUpcomingAutoplayDuplicate(track.id);
      final insertAt = math.min(baseQ.length, state.queueIndex + 1);
      final nextQ = [
        ...baseQ.take(insertAt),
        track,
        ...baseQ.skip(insertAt),
      ];
      state = state.copyWith(queue: nextQ, autoplayTrackIds: updatedAutoplay);
    }
    _persistQueue();
    showToast('"${track.title}" will play next');
  }

  void removeFromQueue(int index) {
    _userInitiated = true;
    if (index < 0 || index >= state.queue.length) return;
    final removed = state.queue[index];
    final nextQ = [...state.queue]..removeAt(index);
    _unshuffledQueue?.removeWhere((t) => t.id == removed.id);
    final nextAutoplay = <String>{...state.autoplayTrackIds}
      ..removeWhere((id) => !nextQ.any((t) => t.id == id));

    if (nextQ.isEmpty) {
      _playRequestSeq++;
      unawaited(_bridge.stop());
      state = state.copyWith(
        queue: const [],
        queueIndex: 0,
        autoplayTrackIds: const {},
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
      state = state.copyWith(
        queue: nextQ,
        queueIndex: state.queueIndex - 1,
        autoplayTrackIds: nextAutoplay,
      );
      _persistQueue();
      showToast('Removed "${removed.title}" from queue');
      return;
    }

    if (index > state.queueIndex) {
      state = state.copyWith(queue: nextQ, autoplayTrackIds: nextAutoplay);
      _persistQueue();
      showToast('Removed "${removed.title}" from queue');
      return;
    }

    final nextIdx = math.min(index, nextQ.length - 1);
    final nextTarget = nextQ[nextIdx];
    final wasPlaying = state.isPlaying;
    state = state.copyWith(
      queue: nextQ,
      queueIndex: nextIdx,
      autoplayTrackIds: nextAutoplay,
    );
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
    final active = state.queueIndex >= 0 && state.queueIndex < state.queue.length
        ? state.queue[state.queueIndex]
        : state.currentTrack;
    final nextQ = active != null ? [active] : const <Track>[];
    _sessionSeedTrack = active;
    _unshuffledQueue = null;
    state = state.copyWith(queue: nextQ, queueIndex: 0, autoplayTrackIds: const {});
    _persistQueue();
    showToast('Cleared upcoming queue');
  }

  Future<void> startTrackRadio(Track seedTrack) async {
    _userInitiated = true;
    _sessionSeedTrack = seedTrack;
    _unshuffledQueue = null;
    final radioSeq = _playRequestSeq;
    final lib = ref.read(libraryProvider);
    final radioSettings = ref.read(settingsProvider);
    final hideExplicit = radioSettings.hideExplicit;
    final initialPool = hideExplicit
        ? lib.catalog.where((t) => !t.explicit || t.id == seedTrack.id).toList()
        : lib.catalog;
    final preferLiveNativeRadio =
        _bridge.isNativeAvailable && seedTrack.source != MusicProviderId.local;
    final initialQ = preferLiveNativeRadio
        ? [seedTrack]
        : buildTrackRadioQueue(
            seedTrack,
            initialPool,
            lib.tasteProfile,
            limit: 40,
            studioAudioOnly: radioSettings.studioAudioOnly,
            energyBias: radioSettings.autoplayEnergyBias,
          );
    final previousTrack = state.currentTrack;
    state = state.copyWith(
      queue: initialQ,
      queueIndex: 0,
      currentTrack: seedTrack,
      autoplayTrackIds: initialQ.skip(1).map((t) => t.id).toSet(),
      clearPlaylistContext: true,
    );
    ref.read(libraryProvider.notifier).recordPlay(seedTrack);
    showToast('Starting radio from "${seedTrack.title}"');
    await _loadAudioSource(seedTrack, previousTrack: previousTrack);
    if (_disposed || radioSeq + 1 < _playRequestSeq) return;

    final fresh = await _api.fetchPersonalizedRecommendations(seedTrack, lib.activeMood);
    if (_disposed || radioSeq + 1 < _playRequestSeq) return;
    ref.read(libraryProvider.notifier).registerTracks(fresh);
    final updatedLib = ref.read(libraryProvider);
    final updatedSettings = ref.read(settingsProvider);
    final allowSeedProvider = seedTrack.source == MusicProviderId.seed;
    final eligibleFresh = fresh.where((t) {
      if (t.id == seedTrack.id) return false;
      if (updatedSettings.hideExplicit && t.explicit) return false;
      if (isTrackBlocked(t, updatedLib.tasteProfile)) return false;
      if (updatedSettings.studioAudioOnly && !isStudioAudioTrack(t)) return false;
      if (!allowSeedProvider && t.source == MusicProviderId.seed) return false;
      return true;
    }).toList();
    final similarCatalog = (!preferLiveNativeRadio || eligibleFresh.length < 12)
        ? updatedLib.catalog
            .where((t) =>
                t.id != seedTrack.id &&
                (!updatedSettings.hideExplicit || !t.explicit) &&
                !isTrackBlocked(t, updatedLib.tasteProfile) &&
                (!updatedSettings.studioAudioOnly || isStudioAudioTrack(t)) &&
                (allowSeedProvider || t.source != MusicProviderId.seed) &&
                isTrackSimilarToSeed(t, seedTrack))
            .toList()
        : const <Track>[];
    final rankedTail = preferLiveNativeRadio && eligibleFresh.isNotEmpty
        ? <Track>[
            ...eligibleFresh,
            for (final t in rankRecommendations(
              similarCatalog,
              updatedLib.tasteProfile,
              limit: 24,
              maxPerArtist: 3,
              seedTrack: seedTrack,
              excludeIds: {seedTrack.id, ...eligibleFresh.map((e) => e.id)},
              studioAudioOnly: updatedSettings.studioAudioOnly,
              energyBias: updatedSettings.autoplayEnergyBias,
            ).map((s) => s.track))
              t,
          ].take(44).toList()
        : rankRecommendations(
            [...eligibleFresh, ...similarCatalog],
            updatedLib.tasteProfile,
            limit: 44,
            maxPerArtist: 3,
            seedTrack: seedTrack,
            excludeIds: {seedTrack.id},
            studioAudioOnly: updatedSettings.studioAudioOnly,
            energyBias: updatedSettings.autoplayEnergyBias,
          ).map((s) => s.track).toList();
    final explicitQueued = state.queue
        .skip(state.queueIndex + 1)
        .where((t) => !state.autoplayTrackIds.contains(t.id) && t.id != seedTrack.id)
        .toList();
    final explicitIds = explicitQueued.map((t) => t.id).toSet();
    final dedupedTail = rankedTail.where((t) => !explicitIds.contains(t.id)).toList();
    final activeSeed = state.currentTrack ?? seedTrack;
    final enriched = [activeSeed, ...explicitQueued, ...dedupedTail];
    state = state.copyWith(
      queue: enriched,
      queueIndex: 0,
      autoplayTrackIds: dedupedTail.map((t) => t.id).toSet(),
    );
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
    if (ref.read(settingsProvider).autoplayEnabled != enabled) {
      ref.read(settingsProvider.notifier).setAutoplayEnabled(enabled);
    }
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

  void _apply30SecondRule(
    Track track, {
    required bool explicitlySkipped,
    required bool completed,
  }) {
    final listenedSec = math.max(
      _listenStopwatch.elapsed.inSeconds.toDouble(),
      math.max(_maxObservedPositionSec, state.currentTime),
    );
    final isNegativeSkip = explicitlySkipped && !completed && listenedSec < 30.0;
    final libNotifier = ref.read(libraryProvider.notifier);

    if (isNegativeSkip) {
      libNotifier.recordSkip(track);
      _recalculateAutoplayWindowAfterSkip(track);
    } else if (completed || listenedSec >= 30.0) {
      libNotifier.recordComplete(track);
      if (state.infiniteRadio &&
          (state.autoplayTrackIds.contains(track.id) || state.activePlaylistContextId != null)) {
        _sessionSeedTrack = track;
      }
    }

    final backendUrl = ref.read(libraryProvider).apiVault.backendUrl;
    if (backendUrl.trim().isNotEmpty) {
      unawaited(
        _api.sendQueueFeedback(
          backendUrl,
          sessionId: _queueSessionId,
          trackId: track.id,
          listenedSec: listenedSec,
          completed: completed,
          explicitlySkipped: explicitlySkipped,
        ),
      );
    }
  }

  /// Recalculates upcoming Autoplay tracks when a song is skipped before 30s,
  /// keeping explicitly queued tracks intact while pivoting recommendations away.
  void _recalculateAutoplayWindowAfterSkip(Track skippedTrack) {
    if (state.queue.isEmpty || state.autoplayTrackIds.isEmpty) return;
    final head = state.queue.take(state.queueIndex + 1).toList();
    final unplayed = state.queue.skip(state.queueIndex + 1).toList();
    final explicitUpcoming = unplayed
        .where((t) => !state.autoplayTrackIds.contains(t.id))
        .toList();

    final lib = ref.read(libraryProvider);
    final settings = ref.read(settingsProvider);
    final hideExplicit = settings.hideExplicit;
    final seed = _effectiveSeedTrack;
    final skippedArtists = splitArtistNames(skippedTrack.artist).map(normalizeText).toSet();
    final skippedGenres = skippedTrack.genres.map(normalizeText).toSet();
    final skippedMoods = skippedTrack.moods.map(normalizeText).toSet();

    final excludeIds = <String>{
      ...head.map((t) => t.id),
      ...explicitUpcoming.map((t) => t.id),
      skippedTrack.id,
    };

    final existingAutoplay = unplayed
        .where((t) =>
            state.autoplayTrackIds.contains(t.id) &&
            t.id != skippedTrack.id &&
            (!hideExplicit || !t.explicit) &&
            !isTrackBlocked(t, lib.tasteProfile) &&
            (!settings.studioAudioOnly || isStudioAudioTrack(t)))
        .toList();

    // Score existing YouTube Mix / Autoplay items without dropping related-artist
    // tracks via requireSeedSimilarity:true; only fall back to catalog if < 5 remain.
    final scoredAutoplay = rankRecommendations(
      existingAutoplay,
      lib.tasteProfile,
      limit: math.max(15, existingAutoplay.length),
      maxPerArtist: 3,
      excludeIds: excludeIds,
      seedTrack: seed,
      requireSeedSimilarity: false,
      studioAudioOnly: settings.studioAudioOnly,
      energyBias: settings.autoplayEnergyBias,
    );

    final combinedScored = <ScoredTrack>[...scoredAutoplay];
    if (existingAutoplay.length < 5) {
      final fallbackPool = lib.catalog.where((t) =>
          !excludeIds.contains(t.id) &&
          !existingAutoplay.any((a) => a.id == t.id) &&
          (!hideExplicit || !t.explicit) &&
          !isTrackBlocked(t, lib.tasteProfile) &&
          (seed?.source == MusicProviderId.seed || t.source != MusicProviderId.seed));
      final fallbackScored = rankRecommendations(
        fallbackPool.toList(),
        lib.tasteProfile,
        limit: 15 - combinedScored.length,
        maxPerArtist: 3,
        excludeIds: {...excludeIds, ...combinedScored.map((s) => s.track.id)},
        seedTrack: seed,
        requireSeedSimilarity: seed != null,
        studioAudioOnly: settings.studioAudioOnly,
        energyBias: settings.autoplayEnergyBias,
      );
      combinedScored.addAll(fallbackScored);
    }

    // De-prioritize tracks sharing the skipped artist, genre, or mood
    combinedScored.sort((a, b) {
      double penaltyFor(Track t) {
        var p = 0.0;
        if (splitArtistNames(t.artist).map(normalizeText).any(skippedArtists.contains)) {
          p -= 1.5;
        }
        if (t.genres.any((g) => skippedGenres.contains(normalizeText(g)))) {
          p -= 1.4;
        } else if (t.moods.any((m) => skippedMoods.contains(normalizeText(m)))) {
          p -= 0.6;
        }
        return p;
      }

      return (b.score + penaltyFor(b.track)).compareTo(a.score + penaltyFor(a.track));
    });

    final pivotedAutoplay = combinedScored.map((s) => s.track).toList(growable: false);
    final nextQ = [...head, ...explicitUpcoming, ...pivotedAutoplay];
    state = state.copyWith(
      queue: nextQ,
      autoplayTrackIds: pivotedAutoplay.map((t) => t.id).toSet(),
    );
    _persistQueue();
  }

  Future<void> nextTrack({bool userSkipped = false}) async {
    final active = state.currentTrack;
    if (userSkipped && active != null) {
      _apply30SecondRule(active, explicitlySkipped: true, completed: false);
    }

    if (!userSkipped && state.repeatMode == RepeatMode.one && active != null) {
      final loopTrim = ref.read(settingsProvider).trackTrims[active.id];
      _trimAutoSkippedTrackId = null;
      seekTo(loopTrim != null && loopTrim.startSec > 0.2 ? loopTrim.startSec : 0);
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
        final seed = _effectiveSeedTrack;
        if (seed != null) {
          final beforeSeq = _playRequestSeq;
          final fetched = await _extendQueueNearEnd(seed, forceNow: true);
          if (beforeSeq != _playRequestSeq) return;
          workingQueue = state.queue;
          nextIdx = state.queueIndex + 1;
          if (fetched.isEmpty || nextIdx >= workingQueue.length) {
            if (!userSkipped) {
              state = state.copyWith(isPlaying: false);
              return;
            }
            nextIdx = 0;
          }
        } else {
          if (!userSkipped) {
            state = state.copyWith(isPlaying: false);
            return;
          }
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
    final previousTrack = state.currentTrack;
    state = state.copyWith(queueIndex: finalIdx, currentTrack: target);
    ref.read(libraryProvider.notifier).recordPlay(target);
    unawaited(_storage.saveQueueState(workingQueue, finalIdx));
    final reqSeq = _playRequestSeq;
    final resolved = await _loadAudioSource(target, previousTrack: previousTrack);
    if (_disposed || reqSeq + 1 < _playRequestSeq) return;

    final remaining = state.queue.length - 1 - state.queueIndex;
    final seed = _tailSeedTrack ?? resolved;
    if (state.infiniteRadio && state.repeatMode == RepeatMode.off && remaining <= _tailExtendThreshold) {
      unawaited(_extendQueueNearEnd(seed));
    }
  }

  void _startListenTracking(Track track) {
    _listenStopwatch.reset();
    _listenStopwatch.start();
    _maxObservedPositionSec = 0.0;
  }

  void _stopListenTracking() {
    _listenStopwatch.stop();
  }

  Future<void> _logHistoryIfEligible(Track track) async {
    final listenedSec = math.max(
      _listenStopwatch.elapsed.inSeconds,
      _maxObservedPositionSec.round(),
    );
    _listenStopwatch.reset();
    _maxObservedPositionSec = 0.0;
    if (listenedSec < 15) return;
    if (ref.read(settingsProvider).pauseListenHistory) return;
    final entry = PlayHistoryEntry(
      trackId: track.id,
      title: track.title,
      artist: track.artist,
      artworkUrl: track.artworkUrl,
      durationSec: track.durationSec,
      playedAtMs: DateTime.now().millisecondsSinceEpoch,
      listenedSec: listenedSec,
      sourceType: (track.source == MusicProviderId.local ||
              (track.audioUrl?.startsWith('file:') ?? false) ||
              (track.audioUrl?.startsWith('content:') ?? false))
          ? 'local'
          : 'stream',
    );
    await _history.insert(entry);
    if (_disposed) return;
    ref.read(historyRevisionProvider.notifier).bump();
    _maybeAutoCacheMostPlayed(track);
  }

  void _maybeAutoCacheMostPlayed(Track track) {
    if (_disposed) return;
    final settings = ref.read(settingsProvider);
    if (!settings.autoCacheMostPlayed) return;
    if (track.source == MusicProviderId.local || track.streamType == StreamType.none) return;
    final playCount = ref.read(libraryProvider).tasteProfile.playCounts[track.id] ?? 0;
    if (playCount < settings.autoCacheMinPlays) return;

    unawaited(
      _bridge
          .cacheTrackForOffline(
            track,
            playCount: playCount,
            maxCacheMb: settings.maxOfflineCacheMb,
          )
          .then((_) {
        if (!_disposed) {
          unawaited(ref.read(libraryProvider.notifier).refreshOfflineCache());
        }
      }),
    );
  }

  Future<void> prevTrack({bool forcePrevious = false}) async {
    if (!forcePrevious && state.currentTime > 3) {
      seekTo(0);
      return;
    }
    if (state.queue.isEmpty) return;
    if (state.queueIndex <= 0 &&
        (state.repeatMode != RepeatMode.all || state.queue.length <= 1)) {
      final active = state.currentTrack ?? state.queue.first;
      final startTrim = ref.read(settingsProvider).trackTrims[active.id];
      seekTo(startTrim != null && startTrim.startSec > 0.2 ? startTrim.startSec : 0);
      return;
    }
    final prevIdx = state.queueIndex > 0 ? state.queueIndex - 1 : state.queue.length - 1;
    final target = state.queue[prevIdx];
    final previousTrack = state.currentTrack;
    state = state.copyWith(queueIndex: prevIdx, currentTrack: target);
    ref.read(libraryProvider.notifier).recordPlay(target);
    unawaited(_storage.saveQueueState(state.queue, prevIdx));
    await _loadAudioSource(target, previousTrack: previousTrack);
  }
}

final playerProvider = NotifierProvider<PlayerNotifier, PlayerState>(PlayerNotifier.new);
