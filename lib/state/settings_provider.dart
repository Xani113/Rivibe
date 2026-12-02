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
        bassBoostStrength: s.bassBoostStrength,
        reverbPreset: s.reverbPreset,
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
        prev.contentCountry != next.contentCountry ||
        prev.bassBoostStrength != next.bassBoostStrength ||
        prev.reverbPreset != next.reverbPreset;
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

  void applyAudioPreset(AudioEffectPreset preset) => _applyUpdate(
        state.copyWith(
          activePreset: preset,
          playbackSpeed: preset.speed,
          pitchSemitones: preset.pitchSemitones,
          bassBoostStrength: preset.bassBoostStrength,
          reverbPreset: preset.reverbPreset,
        ),
      );

  void setBassBoostStrength(int strength) =>
      _applyUpdate(state.copyWith(bassBoostStrength: strength));

  void setReverbPreset(int preset) =>
      _applyUpdate(state.copyWith(reverbPreset: preset));

  void setSmartCrossfade(bool enabled) =>
      _applyUpdate(state.copyWith(smartCrossfade: enabled));

  void setAutoSwitchDeviceProfile(bool enabled) =>
      _applyUpdate(state.copyWith(autoSwitchDeviceProfile: enabled));

  void saveDeviceProfile(AudioOutputRoute route, DeviceAudioProfile profile) {
    final nextMap = Map<String, DeviceAudioProfile>.from(state.deviceProfiles);
    nextMap[route.name] = profile;
    _applyUpdate(state.copyWith(deviceProfiles: nextMap));
  }

  void setTrackAudioPreset(String trackId, AudioEffectPreset? preset) {
    final nextMap = Map<String, AudioEffectPreset>.from(state.trackAudioPresets);
    if (preset == null) {
      nextMap.remove(trackId);
    } else {
      nextMap[trackId] = preset;
    }
    _applyUpdate(state.copyWith(trackAudioPresets: nextMap));
  }

  void setPlaylistAudioPreset(String playlistId, AudioEffectPreset? preset) {
    final nextMap = Map<String, AudioEffectPreset>.from(state.playlistAudioPresets);
    if (preset == null) {
      nextMap.remove(playlistId);
    } else {
      nextMap[playlistId] = preset;
    }
    _applyUpdate(state.copyWith(playlistAudioPresets: nextMap));
  }

  void setTrackTrim(String trackId, TrackTrimRange? trim) {
    final nextMap = Map<String, TrackTrimRange>.from(state.trackTrims);
    if (trim == null || !trim.isActive) {
      nextMap.remove(trackId);
    } else {
      nextMap[trackId] = trim;
    }
    _applyUpdate(state.copyWith(trackTrims: nextMap));
  }

  void setStudioAudioOnly(bool enabled) =>
      _applyUpdate(state.copyWith(studioAudioOnly: enabled));

  void setAutoplayEnergyBias(double bias) =>
      _applyUpdate(state.copyWith(autoplayEnergyBias: bias));

  void setPreferLocalFiles(bool enabled) =>
      _applyUpdate(state.copyWith(preferLocalFiles: enabled));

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
