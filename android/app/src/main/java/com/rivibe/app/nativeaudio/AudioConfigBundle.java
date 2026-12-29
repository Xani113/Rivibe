package com.rivibe.app.nativeaudio;

import android.os.Bundle;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

/**
 * Android Bundle serializer/deserializer for {@link AudioQualityConfig.AudioEngineConfig}.
 */
public final class AudioConfigBundle {

    private static final String KEY_CROSSFADE_SEC = "crossfadeSec";
    private static final String KEY_GAPLESS = "gapless";
    private static final String KEY_SKIP_SILENCE = "skipSilence";
    private static final String KEY_LOUDNESS_NORM = "loudnessNormalization";
    private static final String KEY_AUDIO_QUALITY = "audioQuality";
    private static final String KEY_PLAYBACK_SPEED = "playbackSpeed";
    private static final String KEY_PITCH_RATIO = "pitchRatio";
    private static final String KEY_CONTENT_COUNTRY = "contentCountry";
    private static final String KEY_BASS_BOOST_STRENGTH = "bassBoostStrength";
    private static final String KEY_REVERB_PRESET = "reverbPreset";
    private static final String KEY_SMART_CROSSFADE = "smartCrossfade";

    private AudioConfigBundle() {}

    @NonNull
    public static Bundle toBundle(@NonNull AudioQualityConfig.AudioEngineConfig cfg) {
        Bundle b = new Bundle();
        b.putInt(KEY_CROSSFADE_SEC, cfg.crossfadeSec);
        b.putBoolean(KEY_GAPLESS, cfg.gapless);
        b.putBoolean(KEY_SKIP_SILENCE, cfg.skipSilence);
        b.putBoolean(KEY_LOUDNESS_NORM, cfg.loudnessNormalization);
        b.putString(KEY_AUDIO_QUALITY, cfg.audioQuality);
        b.putFloat(KEY_PLAYBACK_SPEED, cfg.playbackSpeed);
        b.putFloat(KEY_PITCH_RATIO, cfg.pitchRatio);
        b.putString(KEY_CONTENT_COUNTRY, cfg.contentCountry);
        b.putInt(KEY_BASS_BOOST_STRENGTH, cfg.bassBoostStrength);
        b.putInt(KEY_REVERB_PRESET, cfg.reverbPreset);
        b.putBoolean(KEY_SMART_CROSSFADE, cfg.smartCrossfade);
        return b;
    }

    @NonNull
    public static AudioQualityConfig.AudioEngineConfig fromBundle(@Nullable Bundle b) {
        if (b == null || b.isEmpty()) {
            return NativeStreamRegistry.getInstance().getAudioConfig();
        }
        return new AudioQualityConfig.AudioEngineConfig(
                b.getInt(KEY_CROSSFADE_SEC, 0),
                b.getBoolean(KEY_GAPLESS, true),
                b.getBoolean(KEY_SKIP_SILENCE, false),
                b.getBoolean(KEY_LOUDNESS_NORM, false),
                b.getString(KEY_AUDIO_QUALITY, "AUTO"),
                b.getFloat(KEY_PLAYBACK_SPEED, 1.0f),
                b.getFloat(KEY_PITCH_RATIO, 1.0f),
                b.getString(KEY_CONTENT_COUNTRY, ""),
                b.getInt(KEY_BASS_BOOST_STRENGTH, 0),
                b.getInt(KEY_REVERB_PRESET, 0),
                b.getBoolean(KEY_SMART_CROSSFADE, false)
        );
    }
}
