import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/diag_log.dart';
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
  bool _nativeQueueHydrated = false;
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
  double? _pendingSeekTargetSec;
  double? _pendingSeekOriginSec;
  String? _pendingSeekTrackId;
  DateTime? _seekGraceUntil;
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
        if (prev != next && _bridge.isNativeAvailable) {
          unawaited(_bridge.setInfiniteRadioNative(next));
        }
      },
    );
    ref.listen<bool>(
      settingsProvider.select((s) => s.hideExplicit),
      (prev, next) {
        if (prev != next && _bridge.isNativeAvailable) {
          unawaited(_bridge.setHideExplicitNative(next));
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
    final result = await _api.fetchLyrics(
      track.artist,
      track.title,
      youtubeVideoId: track.youtubeVideoId,
      durationSec: track.durationSec > 0 ? track.durationSec : null,
      forceRefresh: force,
    );
    if (seq == _lyricsRequestSeq) {
      state = state.copyWith(lyrics: result, isLoadingLyrics: false);
    }
  }

  void _persistQueue() {
    unawaited(_storage.saveQueueState(state.queue, state.queueIndex));
  }

  Track _applyLocalFilePreference(Track track) {
    final settings = ref.read(settingsProvider);
    if (!settings.preferLocalFiles || track.source == MusicProviderId.local) {
      return track;
    }
    final matchedLocal = LocalTrackMatcher.findBestLocalMatch(
      track,
      ref.read(libraryProvider).localTracks,
    );
    if (matchedLocal == null) return track;
    return matchedLocal.copyWith(
      artworkUrl: matchedLocal.artworkUrl.isNotEmpty
          ? matchedLocal.artworkUrl
          : track.artworkUrl,
      genres: track.genres.isNotEmpty ? track.genres : matchedLocal.genres,
      moods: track.moods.isNotEmpty ? track.moods : matchedLocal.moods,
    );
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
        smartCrossfade: settings.smartCrossfade,
      ),
    );
  }

  void _handleNativeEvent(NativeAudioEvent event) {
    if (_disposed) return;
    switch (event) {
      case QueueSnapshotEvent(
        :final items,
        :final queueIndex,
        :final snapshot,
        :final repeatMode,
        :final shuffle,
        :final autoplayIds,
        :final previousTrackId,
        :final autoTransition,
      ):
        _applyNativeQueueSnapshot(
          items: items,
          queueIndex: queueIndex,
          snapshot: snapshot,
          repeatMode: repeatMode,
          shuffle: shuffle,
          autoplayIds: autoplayIds,
          previousTrackId: previousTrackId,
          autoTransition: autoTransition,
        );
      case PlaybackStateEvent(:final snapshot):
        final active = state.currentTrack;
        if (active == null || snapshot.trackId != active.id) return;
        final nextDur = snapshot.duration > 0 ? snapshot.duration : state.duration;
        var nextTime = nextDur > 0
            ? snapshot.currentTime.clamp(0.0, nextDur)
            : math.max(0.0, snapshot.currentTime);
        if (_pendingSeekTargetSec != null && _pendingSeekTrackId == active.id) {
          final target = _pendingSeekTargetSec!;
          final origin = _pendingSeekOriginSec ?? target;
          final grace = _seekGraceUntil;
          final isStalePreSeek = target >= origin
              ? nextTime < target - 2.0 && nextTime <= origin + 3.5
              : nextTime > target + 2.0 && nextTime >= origin - 2.0;
          if (!isStalePreSeek ||
              (nextTime - target).abs() <= 2.0 ||
              grace == null ||
              !DateTime.now().isBefore(grace)) {
            _pendingSeekTargetSec = null;
            _pendingSeekOriginSec = null;
            _pendingSeekTrackId = null;
            _seekGraceUntil = null;
          } else {
            nextTime = target;
          }
        }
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
        DiagLog.instance.error('player', message);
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

  void _applyNativeQueueSnapshot({
    required List<Track> items,
    required int queueIndex,
    required NativePlaybackSnapshot snapshot,
    required RepeatMode repeatMode,
    bool? shuffle,
    required Set<String> autoplayIds,
    required String previousTrackId,
    required bool autoTransition,
  }) {
    if (_disposed) return;
    if (items.isEmpty) {
      _nativeQueueHydrated = false;
      _stopListenTracking();
      state = state.copyWith(
        queue: const [],
        queueIndex: 0,
        autoplayTrackIds: const {},
        clearCurrentTrack: true,
        isPlaying: false,
        currentTime: 0,
        duration: 0,
        clearLyrics: true,
        repeatMode: repeatMode,
        shuffle: shuffle ?? state.shuffle,
      );
      unawaited(_storage.saveQueueState(const [], 0));
      return;
    }

    _nativeQueueHydrated = true;
    final clampedIdx = queueIndex.clamp(0, items.length - 1);
    final activeTrack = items[clampedIdx];
    final prevTrack = state.currentTrack;
    final trackChanged = prevTrack?.id != activeTrack.id;

    ref.read(libraryProvider.notifier).registerTracks(items);

    if (_unshuffledQueue != null) {
      final savedIds = _unshuffledQueue!.map((t) => t.id).toSet();
      final additions = items.where((t) => !savedIds.contains(t.id)).toList(growable: false);
      if (additions.isNotEmpty) {
        _unshuffledQueue = [..._unshuffledQueue!, ...additions];
      }
    }

    final nextDur = snapshot.duration > 0
        ? snapshot.duration
        : (trackChanged
            ? (activeTrack.durationSec > 0 ? activeTrack.durationSec : 200).toDouble()
            : (state.duration > 0 ? state.duration : 200.0));
    final nextTime = trackChanged
        ? (nextDur > 0 ? snapshot.currentTime.clamp(0.0, nextDur) : 0.0)
        : (nextDur > 0 ? snapshot.currentTime.clamp(0.0, nextDur) : math.max(0.0, snapshot.currentTime));

    if (trackChanged) {
      _pendingSeekTargetSec = null;
      _pendingSeekOriginSec = null;
      _pendingSeekTrackId = null;
      _seekGraceUntil = null;
      if (prevTrack != null && (previousTrackId.isEmpty || previousTrackId == prevTrack.id)) {
        if (autoTransition) {
          _apply30SecondRule(prevTrack, explicitlySkipped: false, completed: true);
        }
        unawaited(_logHistoryIfEligible(prevTrack));
      }
      _stopListenTracking();
      ref.read(libraryProvider.notifier).recordPlay(activeTrack);
      _startListenTracking(activeTrack);
      _trimAutoSkippedTrackId = null;
      _refreshTint(activeTrack);
      _loadLyricsForTrack(activeTrack);
      _syncEffectiveAudioConfig(activeTrack);
    }

    state = state.copyWith(
      queue: items,
      queueIndex: clampedIdx,
      currentTrack: activeTrack,
      repeatMode: repeatMode,
      shuffle: shuffle ?? state.shuffle,
      autoplayTrackIds: autoplayIds,
      isPlaying: snapshot.isPlaying,
      currentTime: nextTime,
      duration: nextDur,
      clearPlaybackNotice: trackChanged,
    );
    unawaited(_storage.saveQueueState(items, clampedIdx));

    if (trackChanged) {
      final trim = ref.read(settingsProvider).trackTrims[activeTrack.id];
      if (trim != null && trim.startSec > 0.2 && (nextDur <= 0 || trim.startSec < nextDur - 1.0)) {
        seekTo(trim.startSec);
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

  ({List<Track> queue, int startIndex, List<Track>? unshuffled}) _preparePlayOrder({
    required List<Track> baseList,
    required Track resolvedTrack,
    required Track rawTrack,
    required bool shuffle,
    required bool prioritizePickedFirst,
  }) {
    final startIdx = math.max(
      0,
      baseList.indexWhere((t) => t.id == resolvedTrack.id || t.id == rawTrack.id),
    );
    if (!shuffle || baseList.length <= 1) {
      return (queue: baseList, startIndex: startIdx, unshuffled: null);
    }
    if (prioritizePickedFirst) {
      final chosen = baseList[startIdx];
      final remaining = [
        for (var i = 0; i < baseList.length; i++)
          if (i != startIdx) baseList[i],
      ];
      final ordered = [
        chosen,
        ...(remaining.length > 1 ? shuffleUpcomingList(remaining) : remaining),
      ];
      return (queue: ordered, startIndex: 0, unshuffled: List<Track>.from(baseList));
    }
    if (baseList.length - 1 - startIdx > 1) {
      final ordered = [
        ...baseList.take(startIdx + 1),
        ...shuffleUpcomingList(baseList.skip(startIdx + 1).toList()),
      ];
      return (queue: ordered, startIndex: startIdx, unshuffled: List<Track>.from(baseList));
    }
    return (queue: baseList, startIndex: startIdx, unshuffled: List<Track>.from(baseList));
  }

  Future<void> playTrack(
    Track track, {
    List<Track>? contextTracks,
    bool appendSimilar = false,
    String? playlistId,
    bool? enableShuffle,
  }) async {
    _userInitiated = true;
    _sessionSeedTrack = track;
    final lib = ref.read(libraryProvider);
    final settings = ref.read(settingsProvider);
    final hideExplicit = settings.hideExplicit;
    final resolvedTrack = _applyLocalFilePreference(track);
    final nextShuffle = enableShuffle ?? state.shuffle;

    if (_bridge.isNativeAvailable) {
      final reqSeq = ++_playRequestSeq;
      _unshuffledQueue = null;

      final useYouTubeRadio =
          (appendSimilar || contextTracks == null || contextTracks.isEmpty) &&
              resolvedTrack.source != MusicProviderId.local &&
              (resolvedTrack.youtubeVideoId?.isNotEmpty ?? false);

      final List<Track> baseList;
      if (useYouTubeRadio) {
        baseList = [resolvedTrack];
      } else if (contextTracks != null && contextTracks.isNotEmpty) {
        final filtered = hideExplicit
            ? contextTracks.where((t) => !t.explicit || t.id == resolvedTrack.id).toList()
            : contextTracks;
        final resolvedList = filtered
            .map((t) => t.id == track.id ? resolvedTrack : _applyLocalFilePreference(t))
            .toList();
        final found = resolvedList.indexWhere((t) => t.id == resolvedTrack.id || t.id == track.id);
        baseList = found >= 0 ? resolvedList : [resolvedTrack, ...resolvedList];
      } else {
        baseList = [resolvedTrack];
      }

      final prepared = _preparePlayOrder(
        baseList: baseList,
        resolvedTrack: resolvedTrack,
        rawTrack: track,
        shuffle: nextShuffle,
        prioritizePickedFirst: enableShuffle == true && !useYouTubeRadio,
      );
      _unshuffledQueue = prepared.unshuffled;
      final nextQueue = prepared.queue;
      final startIdx = prepared.startIndex;

      final prevTrack = state.currentTrack;
      if (prevTrack != null && prevTrack.id != resolvedTrack.id) {
        unawaited(_logHistoryIfEligible(prevTrack));
      }
      _nativeQueueHydrated = true;
      _stopListenTracking();
      _trimAutoSkippedTrackId = null;
      ref.read(libraryProvider.notifier).registerTracks(nextQueue);
      ref.read(libraryProvider.notifier).recordPlay(resolvedTrack);
      _startListenTracking(resolvedTrack);
      _refreshTint(resolvedTrack);
      _loadLyricsForTrack(resolvedTrack);
      _syncEffectiveAudioConfig(resolvedTrack);

      state = state.copyWith(
        clearPlaybackNotice: true,
        queue: nextQueue,
        queueIndex: startIdx,
        currentTrack: resolvedTrack,
        shuffle: nextShuffle,
        autoplayTrackIds: const {},
        activePlaylistContextId: playlistId,
        clearPlaylistContext: playlistId == null,
        isPlaying: true,
        currentTime: 0,
        duration: (resolvedTrack.durationSec > 0 ? resolvedTrack.durationSec : 200).toDouble(),
      );
      unawaited(_storage.saveQueueState(nextQueue, startIdx));

      try {
        final snap = await _bridge.playQueue(
          mode: useYouTubeRadio ? 'youtube_radio' : 'list',
          tracks: nextQueue,
          startIndex: startIdx,
          playlistId: playlistId ?? '',
          infiniteRadio: state.infiniteRadio,
          hideExplicit: hideExplicit,
          shuffle: nextShuffle,
          alreadyShuffled: !useYouTubeRadio,
          playWhenReady: true,
        );
        if (_disposed || reqSeq != _playRequestSeq) return;
        if (snap != null) {
          _applyNativeQueueSnapshot(
            items: snap.items,
            queueIndex: snap.queueIndex,
            snapshot: snap.snapshot,
            repeatMode: snap.repeatMode,
            shuffle: snap.shuffle,
            autoplayIds: snap.autoplayIds,
            previousTrackId: snap.previousTrackId,
            autoTransition: false,
          );
        }
      } catch (e) {
        if (_disposed || reqSeq != _playRequestSeq) return;
        state = state.copyWith(
          isPlaying: false,
          playbackNotice: 'Could not start stream for "${resolvedTrack.title}": $e',
        );
      }
      return;
    }

    final shouldAppend = appendSimilar || contextTracks == null || contextTracks.length <= 1;

    final radioPool = hideExplicit
        ? lib.catalog.where((t) => !t.explicit || t.id == track.id).toList()
        : lib.catalog;
    final baseList = appendSimilar
        ? [track]
        : (contextTracks != null && contextTracks.isNotEmpty)
            ? contextTracks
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
    final prepared = _preparePlayOrder(
      baseList: rawQueue,
      resolvedTrack: track,
      rawTrack: track,
      shuffle: nextShuffle,
      prioritizePickedFirst: enableShuffle == true,
    );
    _unshuffledQueue = prepared.unshuffled;
    final nextQueue = prepared.queue;
    final nextIdx = prepared.startIndex;

    final previousTrack = state.currentTrack;
    final nextAutoplayIds = <String>{
      if (contextTracks == null || contextTracks.isEmpty)
        for (final t in nextQueue.skip(nextIdx + 1)) t.id,
    };
    state = state.copyWith(
      queue: nextQueue,
      queueIndex: nextIdx,
      currentTrack: track,
      shuffle: nextShuffle,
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

    if (_bridge.isNativeAvailable) {
      if (previousTrack != null && previousTrack.id != target.id) {
        unawaited(_logHistoryIfEligible(previousTrack));
      }
      _stopListenTracking();
      _trimAutoSkippedTrackId = null;
      ref.read(libraryProvider.notifier).recordPlay(target);
      _startListenTracking(target);
      _refreshTint(target);
      _loadLyricsForTrack(target);
      _syncEffectiveAudioConfig(target);
      state = state.copyWith(
        queueIndex: index,
        currentTrack: target,
        isPlaying: true,
        currentTime: 0,
        duration: (target.durationSec > 0 ? target.durationSec : 200).toDouble(),
      );
      unawaited(_storage.saveQueueState(state.queue, index));

      if (!_nativeQueueHydrated) {
        _nativeQueueHydrated = true;
        final settings = ref.read(settingsProvider);
        await _bridge.playQueue(
          mode: 'list',
          tracks: state.queue.map(_applyLocalFilePreference).toList(),
          startIndex: index,
          playlistId: state.activePlaylistContextId ?? '',
          infiniteRadio: state.infiniteRadio,
          hideExplicit: settings.hideExplicit,
          shuffle: state.shuffle,
          alreadyShuffled: true,
          playWhenReady: true,
        );
      } else {
        await _bridge.playQueueIndex(index);
      }
      return;
    }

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
    final resolved = _applyLocalFilePreference(track);
    ref.read(libraryProvider.notifier).registerTracks([resolved]);
    final updatedAutoplay = <String>{...state.autoplayTrackIds}..remove(resolved.id);
    if (state.queue.isEmpty || state.currentTrack == null) {
      _initSingleTrackQueue(resolved, updatedAutoplay);
      if (_bridge.isNativeAvailable) {
        _nativeQueueHydrated = true;
        unawaited(
          _bridge.playQueue(
            mode: 'list',
            tracks: [resolved],
            startIndex: 0,
            infiniteRadio: state.infiniteRadio,
            hideExplicit: ref.read(settingsProvider).hideExplicit,
            shuffle: state.shuffle,
            alreadyShuffled: true,
            playWhenReady: true,
          ),
        );
      }
    } else {
      final baseQ = _stripUpcomingAutoplayDuplicate(resolved.id);
      final firstAutoplayIdx = baseQ.indexWhere(
        (t) => updatedAutoplay.contains(t.id),
        state.queueIndex + 1,
      );
      final insertIdx = firstAutoplayIdx >= 0 ? firstAutoplayIdx : baseQ.length;
      final nextQ = [
        ...baseQ.take(insertIdx),
        resolved,
        ...baseQ.skip(insertIdx),
      ];
      state = state.copyWith(queue: nextQ, autoplayTrackIds: updatedAutoplay);
      if (_bridge.isNativeAvailable) {
        if (_nativeQueueHydrated) {
          unawaited(_bridge.addToQueueNative([resolved]));
        } else {
          _nativeQueueHydrated = true;
          unawaited(
            _bridge.playQueue(
              mode: 'list',
              tracks: nextQ.map(_applyLocalFilePreference).toList(),
              startIndex: state.queueIndex,
              infiniteRadio: state.infiniteRadio,
              hideExplicit: ref.read(settingsProvider).hideExplicit,
              shuffle: state.shuffle,
              alreadyShuffled: true,
              autoplayIds: updatedAutoplay,
              playWhenReady: false,
            ),
          );
        }
      }
    }
    _persistQueue();
    showToast('Added "${resolved.title}" to queue');
  }

  void playNext(Track track) {
    _userInitiated = true;
    final resolved = _applyLocalFilePreference(track);
    ref.read(libraryProvider.notifier).registerTracks([resolved]);
    final updatedAutoplay = <String>{...state.autoplayTrackIds}..remove(resolved.id);
    if (state.queue.isEmpty || state.currentTrack == null) {
      _initSingleTrackQueue(resolved, updatedAutoplay);
      if (_bridge.isNativeAvailable) {
        _nativeQueueHydrated = true;
        unawaited(
          _bridge.playQueue(
            mode: 'list',
            tracks: [resolved],
            startIndex: 0,
            infiniteRadio: state.infiniteRadio,
            hideExplicit: ref.read(settingsProvider).hideExplicit,
            shuffle: state.shuffle,
            alreadyShuffled: true,
            playWhenReady: true,
          ),
        );
      }
    } else {
      final baseQ = _stripUpcomingAutoplayDuplicate(resolved.id);
      final insertAt = math.min(baseQ.length, state.queueIndex + 1);
      final nextQ = [
        ...baseQ.take(insertAt),
        resolved,
        ...baseQ.skip(insertAt),
      ];
      state = state.copyWith(queue: nextQ, autoplayTrackIds: updatedAutoplay);
      if (_bridge.isNativeAvailable) {
        if (_nativeQueueHydrated) {
          unawaited(_bridge.playNextNative([resolved]));
        } else {
          _nativeQueueHydrated = true;
          unawaited(
            _bridge.playQueue(
              mode: 'list',
              tracks: nextQ.map(_applyLocalFilePreference).toList(),
              startIndex: state.queueIndex,
              infiniteRadio: state.infiniteRadio,
              hideExplicit: ref.read(settingsProvider).hideExplicit,
              shuffle: state.shuffle,
              alreadyShuffled: true,
              autoplayIds: updatedAutoplay,
              playWhenReady: false,
            ),
          );
        }
      }
    }
    _persistQueue();
    showToast('"${resolved.title}" will play next');
  }

  void removeFromQueue(int index) {
    _userInitiated = true;
    if (index < 0 || index >= state.queue.length) return;
    final removed = state.queue[index];
    final nextQ = [...state.queue]..removeAt(index);
    _unshuffledQueue?.removeWhere((t) => t.id == removed.id);
    final nextAutoplay = <String>{...state.autoplayTrackIds}
      ..removeWhere((id) => !nextQ.any((t) => t.id == id));

    if (_bridge.isNativeAvailable && _nativeQueueHydrated) {
      unawaited(_bridge.removeFromQueueNative(index));
    }

    if (nextQ.isEmpty) {
      _playRequestSeq++;
      _nativeQueueHydrated = false;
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
      currentTrack: _bridge.isNativeAvailable ? nextTarget : state.currentTrack,
    );
    showToast('Removed "${removed.title}" from queue');

    if (!_bridge.isNativeAvailable) {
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
    if (_bridge.isNativeAvailable && _nativeQueueHydrated) {
      unawaited(_bridge.moveQueueItemNative(fromIndex, toIndex));
    }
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
    if (_bridge.isNativeAvailable && _nativeQueueHydrated) {
      unawaited(_bridge.clearUpcomingQueueNative());
    }
    _persistQueue();
    showToast('Cleared upcoming queue');
  }

  Future<void> startTrackRadio(Track seedTrack) async {
    _userInitiated = true;
    _sessionSeedTrack = seedTrack;
    _unshuffledQueue = null;
    final resolvedSeed = _applyLocalFilePreference(seedTrack);
    final radioSettings = ref.read(settingsProvider);

    if (_bridge.isNativeAvailable && resolvedSeed.source != MusicProviderId.local) {
      final radioSeq = ++_playRequestSeq;
      final keepCurrent = state.currentTrack?.id == resolvedSeed.id && _nativeQueueHydrated;
      _nativeQueueHydrated = true;
      if (!keepCurrent) {
        final prevTrack = state.currentTrack;
        if (prevTrack != null && prevTrack.id != resolvedSeed.id) {
          unawaited(_logHistoryIfEligible(prevTrack));
        }
        _stopListenTracking();
        _trimAutoSkippedTrackId = null;
        ref.read(libraryProvider.notifier).recordPlay(resolvedSeed);
        _startListenTracking(resolvedSeed);
        _refreshTint(resolvedSeed);
        _loadLyricsForTrack(resolvedSeed);
        _syncEffectiveAudioConfig(resolvedSeed);
      }
      state = state.copyWith(
        queue: [resolvedSeed],
        queueIndex: 0,
        currentTrack: resolvedSeed,
        autoplayTrackIds: const {},
        clearPlaylistContext: true,
        isPlaying: true,
      );
      showToast('Starting radio from "${resolvedSeed.title}"');
      try {
        final snap = await _bridge.playQueue(
          mode: 'youtube_radio',
          tracks: [resolvedSeed],
          startIndex: 0,
          infiniteRadio: true,
          hideExplicit: radioSettings.hideExplicit,
          keepCurrentPlayback: keepCurrent,
          shuffle: state.shuffle,
          playWhenReady: true,
        );
        if (_disposed || radioSeq != _playRequestSeq) return;
        if (snap != null) {
          _applyNativeQueueSnapshot(
            items: snap.items,
            queueIndex: snap.queueIndex,
            snapshot: snap.snapshot,
            repeatMode: snap.repeatMode,
            shuffle: snap.shuffle,
            autoplayIds: snap.autoplayIds,
            previousTrackId: snap.previousTrackId,
            autoTransition: false,
          );
        }
      } catch (e) {
        if (_disposed || radioSeq != _playRequestSeq) return;
        state = state.copyWith(
          isPlaying: false,
          playbackNotice: 'Could not start radio for "${resolvedSeed.title}": $e',
        );
      }
      return;
    }

    final radioSeq = _playRequestSeq;
    final lib = ref.read(libraryProvider);
    final hideExplicit = radioSettings.hideExplicit;
    final initialPool = hideExplicit
        ? lib.catalog.where((t) => !t.explicit || t.id == seedTrack.id).toList()
        : lib.catalog;
    final initialQ = buildTrackRadioQueue(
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
    _persistQueue();
  }

  void toggleShuffle() {
    final nextShuffled = !state.shuffle;
    final q = state.queue;
    final idx = state.queueIndex;
    final currentId = state.currentTrack?.id ??
        (idx >= 0 && idx < q.length ? q[idx].id : '');
    if (q.length <= 1 || idx < 0 || idx >= q.length) {
      if (!nextShuffled) _unshuffledQueue = null;
      state = state.copyWith(shuffle: nextShuffled);
      if (_bridge.isNativeAvailable && _nativeQueueHydrated) {
        unawaited(
          _bridge.reorderUpcomingQueueNative(
            const [],
            anchorTrackId: currentId,
            shuffle: nextShuffled,
          ),
        );
      }
      return;
    }

    final prefix = q.take(idx + 1).toList();
    final upcoming = q.skip(idx + 1).toList();

    if (nextShuffled) {
      _unshuffledQueue = List<Track>.from(q);
      if (upcoming.length > 1) {
        final shuffledUpcoming = shuffleUpcomingList(upcoming);
        final nextQ = [...prefix, ...shuffledUpcoming];
        state = state.copyWith(shuffle: true, queue: nextQ);
        if (_bridge.isNativeAvailable && _nativeQueueHydrated) {
          unawaited(
            _bridge.reorderUpcomingQueueNative(
              shuffledUpcoming,
              anchorTrackId: currentId,
              shuffle: true,
            ),
          );
        }
        _persistQueue();
        showToast('Shuffle on — Up Next reordered');
        return;
      }
      state = state.copyWith(shuffle: true);
      if (_bridge.isNativeAvailable && _nativeQueueHydrated) {
        unawaited(
          _bridge.reorderUpcomingQueueNative(
            upcoming,
            anchorTrackId: currentId,
            shuffle: true,
          ),
        );
      }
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
      if (_bridge.isNativeAvailable && _nativeQueueHydrated) {
        unawaited(
          _bridge.reorderUpcomingQueueNative(
            restoredUpcoming,
            anchorTrackId: currentId,
            shuffle: false,
          ),
        );
      }
      _persistQueue();
      return;
    }

    state = state.copyWith(shuffle: false);
    if (_bridge.isNativeAvailable && _nativeQueueHydrated) {
      unawaited(
        _bridge.reorderUpcomingQueueNative(
          upcoming,
          anchorTrackId: currentId,
          shuffle: false,
        ),
      );
    }
  }

  void cycleRepeatMode() {
    final next = switch (state.repeatMode) {
      RepeatMode.off => RepeatMode.all,
      RepeatMode.all => RepeatMode.one,
      RepeatMode.one => RepeatMode.off,
    };
    state = state.copyWith(repeatMode: next);
    unawaited(_bridge.setRepeatMode(next));
  }

  void setInfiniteRadio(bool enabled) {
    state = state.copyWith(infiniteRadio: enabled);
    if (_bridge.isNativeAvailable) {
      unawaited(_bridge.setInfiniteRadioNative(enabled));
    }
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
    if (!seconds.isFinite || state.currentTrack == null) return;
    final hasDuration = state.duration.isFinite && state.duration > 0;
    final bounded = hasDuration
        ? seconds.clamp(0.0, state.duration)
        : (seconds < 0 ? 0.0 : seconds);
    _pendingSeekOriginSec = state.currentTime;
    _pendingSeekTargetSec = bounded;
    _pendingSeekTrackId = state.currentTrack?.id;
    _seekGraceUntil = DateTime.now().add(const Duration(milliseconds: 2500));
    state = state.copyWith(currentTime: bounded);
    unawaited(_bridge.seekTo(bounded));
  }

  Future<void> togglePlay() async {
    if (state.currentTrack == null) return;
    if (state.isPlaying) {
      await _bridge.pause();
      state = state.copyWith(isPlaying: false);
    } else if (_bridge.isNativeAvailable && !_nativeQueueHydrated && state.queue.isNotEmpty) {
      _nativeQueueHydrated = true;
      state = state.copyWith(clearPlaybackNotice: true, isPlaying: true);
      try {
        final snap = await _bridge.playQueue(
          mode: 'list',
          tracks: state.queue.map(_applyLocalFilePreference).toList(),
          startIndex: state.queueIndex.clamp(0, state.queue.length - 1),
          playlistId: state.activePlaylistContextId ?? '',
          infiniteRadio: state.infiniteRadio,
          hideExplicit: ref.read(settingsProvider).hideExplicit,
          shuffle: state.shuffle,
          alreadyShuffled: true,
          playWhenReady: true,
        );
        if (_disposed) return;
        if (snap != null) {
          _applyNativeQueueSnapshot(
            items: snap.items,
            queueIndex: snap.queueIndex,
            snapshot: snap.snapshot,
            repeatMode: snap.repeatMode,
            shuffle: snap.shuffle,
            autoplayIds: snap.autoplayIds,
            previousTrackId: snap.previousTrackId,
            autoTransition: false,
          );
        }
      } catch (e) {
        if (_disposed) return;
        state = state.copyWith(
          isPlaying: false,
          playbackNotice: 'Could not start stream for "${state.currentTrack?.title ?? 'track'}": $e',
        );
      }
    } else {
      state = state.copyWith(clearPlaybackNotice: true, isPlaying: true);
      await _bridge.resume();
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
    if (_bridge.isNativeAvailable) return;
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

    if (_bridge.isNativeAvailable) {
      if (!_nativeQueueHydrated) {
        final nextIdx = (state.queueIndex + 1) < state.queue.length ? state.queueIndex + 1 : 0;
        await playQueueIndex(nextIdx);
        return;
      }
      await _bridge.skipToNext();
      return;
    }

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
    if (_bridge.isNativeAvailable) {
      if (!_nativeQueueHydrated) {
        if (state.queueIndex <= 0 &&
            (state.repeatMode != RepeatMode.all || state.queue.length <= 1)) {
          seekTo(0);
          return;
        }
        final prevIdx = state.queueIndex > 0 ? state.queueIndex - 1 : state.queue.length - 1;
        await playQueueIndex(prevIdx);
        return;
      }
      await _bridge.skipToPrevious(forcePrevious: forcePrevious);
      return;
    }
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
