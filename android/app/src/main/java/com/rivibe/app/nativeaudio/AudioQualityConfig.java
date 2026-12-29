package com.rivibe.app.nativeaudio;

import java.util.Locale;
import java.util.Objects;

/**
 * Pure-Java audio quality, country-code normalization, clamping, and engine config value model.
 * Kept free of Android/Media3 imports so it runs directly under JVM unit tests.
 */
public final class AudioQualityConfig {

    public static final int BITRATE_HIGH = 320_000;
    public static final int BITRATE_MEDIUM = 160_000;
    public static final int BITRATE_LOW = 70_000;
    public static final int MAX_CROSSFADE_SEC = 12;
    public static final int MAX_LOUDNESS_GAIN_MB = 600;
    public static final int MAX_BASS_BOOST_STRENGTH = 1000;
    public static final int MAX_REVERB_PRESET = 6;

    private AudioQualityConfig() {}

    public static String normalizeQualityKey(String raw) {
        if (raw == null) return "AUTO";
        String upper = raw.trim().toUpperCase(Locale.US);
        switch (upper) {
            case "LOW":
                return "LOW";
            case "MEDIUM":
                return "MEDIUM";
            case "HIGH":
                return "HIGH";
            case "HIGHEST":
                return "HIGHEST";
            case "AUTO":
            default:
                return "AUTO";
        }
    }

    public static int targetBitrateForQuality(String raw) {
        String key = normalizeQualityKey(raw);
        switch (key) {
            case "LOW":
                return BITRATE_LOW;
            case "MEDIUM":
                return BITRATE_MEDIUM;
            case "AUTO":
            case "HIGH":
            case "HIGHEST":
            default:
                return BITRATE_HIGH;
        }
    }

    public static String normalizeCountryCode(String raw, String fallback) {
        if (raw != null) {
            String upper = raw.trim().toUpperCase(Locale.US);
            if (isIsoAlpha2(upper)) {
                return upper;
            }
        }
        if (fallback != null) {
            String fbUpper = fallback.trim().toUpperCase(Locale.US);
            if (isIsoAlpha2(fbUpper)) {
                return fbUpper;
            }
        }
        return "US";
    }

    public static String normalizeStoredCountry(String raw) {
        if (raw == null) return "";
        String upper = raw.trim().toUpperCase(Locale.US);
        return isIsoAlpha2(upper) ? upper : "";
    }

    private static boolean isIsoAlpha2(String value) {
        return value.length() == 2
                && value.charAt(0) >= 'A' && value.charAt(0) <= 'Z'
                && value.charAt(1) >= 'A' && value.charAt(1) <= 'Z';
    }

    public static int clampCrossfadeSec(int sec) {
        return Math.max(0, Math.min(MAX_CROSSFADE_SEC, sec));
    }

    public static float clampSpeed(double speed) {
        if (!Double.isFinite(speed)) return 1.0f;
        return (float) Math.max(0.5, Math.min(2.0, speed));
    }

    public static float clampPitchRatio(double pitch) {
        if (!Double.isFinite(pitch) || pitch <= 0.0) return 1.0f;
        return (float) Math.max(0.5, Math.min(2.0, pitch));
    }

    public static int clampLoudnessGainMb(int mb) {
        return Math.max(0, Math.min(MAX_LOUDNESS_GAIN_MB, mb));
    }

    public static int clampBassBoostStrength(int strength) {
        return Math.max(0, Math.min(MAX_BASS_BOOST_STRENGTH, strength));
    }

    public static int clampReverbPreset(int preset) {
        return Math.max(0, Math.min(MAX_REVERB_PRESET, preset));
    }

    public static final class AudioEngineConfig {
        public final int crossfadeSec;
        public final boolean gapless;
        public final boolean skipSilence;
        public final boolean loudnessNormalization;
        public final String audioQuality;
        public final float playbackSpeed;
        public final float pitchRatio;
        public final String contentCountry;
        public final int bassBoostStrength;
        public final int reverbPreset;
        public final boolean smartCrossfade;

        public AudioEngineConfig(
                int crossfadeSec,
                boolean gapless,
                boolean skipSilence,
                boolean loudnessNormalization,
                String audioQuality,
                float playbackSpeed,
                float pitchRatio,
                String contentCountry
        ) {
            this(
                    crossfadeSec,
                    gapless,
                    skipSilence,
                    loudnessNormalization,
                    audioQuality,
                    playbackSpeed,
                    pitchRatio,
                    contentCountry,
                    0,
                    0,
                    false
            );
        }

        public AudioEngineConfig(
                int crossfadeSec,
                boolean gapless,
                boolean skipSilence,
                boolean loudnessNormalization,
                String audioQuality,
                float playbackSpeed,
                float pitchRatio,
                String contentCountry,
                int bassBoostStrength,
                int reverbPreset
        ) {
            this(
                    crossfadeSec,
                    gapless,
                    skipSilence,
                    loudnessNormalization,
                    audioQuality,
                    playbackSpeed,
                    pitchRatio,
                    contentCountry,
                    bassBoostStrength,
                    reverbPreset,
                    false
            );
        }

        public AudioEngineConfig(
                int crossfadeSec,
                boolean gapless,
                boolean skipSilence,
                boolean loudnessNormalization,
                String audioQuality,
                float playbackSpeed,
                float pitchRatio,
                String contentCountry,
                int bassBoostStrength,
                int reverbPreset,
                boolean smartCrossfade
        ) {
            this.crossfadeSec = clampCrossfadeSec(crossfadeSec);
            this.gapless = gapless;
            this.skipSilence = skipSilence;
            this.loudnessNormalization = loudnessNormalization;
            this.audioQuality = normalizeQualityKey(audioQuality);
            this.playbackSpeed = clampSpeed(playbackSpeed);
            this.pitchRatio = clampPitchRatio(pitchRatio);
            this.contentCountry = normalizeStoredCountry(contentCountry);
            this.bassBoostStrength = clampBassBoostStrength(bassBoostStrength);
            this.reverbPreset = clampReverbPreset(reverbPreset);
            this.smartCrossfade = smartCrossfade;
        }

        public static AudioEngineConfig defaults() {
            return new AudioEngineConfig(0, true, false, false, "AUTO", 1.0f, 1.0f, "", 0, 0, false);
        }

        @Override
        public boolean equals(Object o) {
            if (this == o) return true;
            if (!(o instanceof AudioEngineConfig)) return false;
            AudioEngineConfig that = (AudioEngineConfig) o;
            return crossfadeSec == that.crossfadeSec
                    && gapless == that.gapless
                    && skipSilence == that.skipSilence
                    && loudnessNormalization == that.loudnessNormalization
                    && Float.compare(that.playbackSpeed, playbackSpeed) == 0
                    && Float.compare(that.pitchRatio, pitchRatio) == 0
                    && bassBoostStrength == that.bassBoostStrength
                    && reverbPreset == that.reverbPreset
                    && smartCrossfade == that.smartCrossfade
                    && Objects.equals(audioQuality, that.audioQuality)
                    && Objects.equals(contentCountry, that.contentCountry);
        }

        @Override
        public int hashCode() {
            return Objects.hash(
                    crossfadeSec,
                    gapless,
                    skipSilence,
                    loudnessNormalization,
                    audioQuality,
                    playbackSpeed,
                    pitchRatio,
                    contentCountry,
                    bassBoostStrength,
                    reverbPreset,
                    smartCrossfade
            );
        }
    }
}
