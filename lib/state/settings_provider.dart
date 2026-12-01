import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/music_models.dart';
import '../services/native_audio_bridge.dart';
import '../services/storage_service.dart';
import 'app_providers.dart';

class SettingsNotifier extends Notifier<PlayerSettings> {
  StorageService get _storage => ref.read(storageServiceProvider);
  NativeAudioBridge get _bridge => ref.read(nativeAudioBridgeProvider);

  bool _disposed = false;

  @override
  PlayerSettings build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
    });

    final initial = _storage.loadPlayerSettings();
    Future.microtask(() {
      if (!_disposed) {
        _syncToNative(initial);
      }
    });
    return initial;
  }

  void _syncToNative(PlayerSettings s) {
    unawaited(
      _bridge.configureAudioEngine(
        crossfadeSec: s.crossfadeSec,
        gapless: s.gapless,
        skipSilence: s.skipSilence,
        loudnessNormalization: s.loudnessNormalization,
        audioQuality: s.audioQuality,
        playbackSpeed: s.playbackSpeed,
        pitch: s.pitchRatio,
        contentCountry: s.contentCountry,
      ),
    );
  }

  bool _engineFieldsChanged(PlayerSettings prev, PlayerSettings next) {
    return prev.crossfadeSec != next.crossfadeSec ||
        prev.gapless != next.gapless ||
        prev.skipSilence != next.skipSilence ||
        prev.loudnessNormalization != next.loudnessNormalization ||
        prev.audioQuality != next.audioQuality ||
        prev.playbackSpeed != next.playbackSpeed ||
        prev.pitchSemitones != next.pitchSemitones ||
        prev.contentCountry != next.contentCountry;
  }

  void _applyUpdate(PlayerSettings next) {
    final prev = state;
    if (next == prev) return;
    state = next;
    unawaited(_storage.savePlayerSettings(next));
    if (_engineFieldsChanged(prev, next)) {
      _syncToNative(next);
    }
  }

  void setCrossfadeSec(int seconds) =>
      _applyUpdate(state.copyWith(crossfadeSec: seconds));

  void setGapless(bool enabled) =>
      _applyUpdate(state.copyWith(gapless: enabled));

  void setSkipSilence(bool enabled) =>
      _applyUpdate(state.copyWith(skipSilence: enabled));

  void setLoudnessNormalization(bool enabled) =>
      _applyUpdate(state.copyWith(loudnessNormalization: enabled));

  void setAudioQuality(AudioQuality quality) =>
      _applyUpdate(state.copyWith(audioQuality: quality));

  void setPlaybackSpeed(double speed) =>
      _applyUpdate(state.copyWith(playbackSpeed: speed));

  void setPitchSemitones(int semitones) =>
      _applyUpdate(state.copyWith(pitchSemitones: semitones));

  void setDynamicAlbumTint(bool enabled) =>
      _applyUpdate(state.copyWith(dynamicAlbumTint: enabled));

  void setLyricsAutoLoad(bool enabled) =>
      _applyUpdate(state.copyWith(lyricsAutoLoad: enabled));

  void setLyricsFontScale(double scale) =>
      _applyUpdate(state.copyWith(lyricsFontScale: scale));

  void setContentCountry(String countryCode) =>
      _applyUpdate(state.copyWith(contentCountry: countryCode));

  void setHideExplicit(bool enabled) =>
      _applyUpdate(state.copyWith(hideExplicit: enabled));

  void setPauseListenHistory(bool enabled) =>
      _applyUpdate(state.copyWith(pauseListenHistory: enabled));

  void setAutoCacheMostPlayed(bool enabled) =>
      _applyUpdate(state.copyWith(autoCacheMostPlayed: enabled));

  void setAutoCacheMinPlays(int minPlays) =>
      _applyUpdate(state.copyWith(autoCacheMinPlays: minPlays));

  void setMaxOfflineCacheMb(int maxMb) =>
      _applyUpdate(state.copyWith(maxOfflineCacheMb: maxMb));

  void setAutoplayEnabled(bool enabled) =>
      _applyUpdate(state.copyWith(autoplayEnabled: enabled));

  void reloadFromStorage() {
    final reloaded = _storage.loadPlayerSettings();
    final changed = reloaded != state;
    if (changed) {
      state = reloaded;
    }
    _syncToNative(reloaded);
  }
}

final settingsProvider =
    NotifierProvider<SettingsNotifier, PlayerSettings>(SettingsNotifier.new);
