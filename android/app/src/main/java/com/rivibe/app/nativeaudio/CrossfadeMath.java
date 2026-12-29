package com.rivibe.app.nativeaudio;

/**
 * Pure-Java crossfade timing and equal-power gain calculations.
 * Kept free of Android/Media3 imports so it runs directly under JVM unit tests.
 */
public final class CrossfadeMath {

    public static final long MIN_TRACK_DURATION_MS = 2_000L;
    public static final long MIN_PLAYED_BEFORE_PREBUFFER_MS = 1_500L;
    public static final long STANDBY_PREBUFFER_EXTRA_MS = 6_000L;
    public static final double MIN_TEMPO_MATCH_RATIO = 0.92;
    public static final double MAX_TEMPO_MATCH_RATIO = 1.08;
    public static final long MAX_OUTRO_SILENCE_TRIM_MS = 12_000L;
    public static final long MAX_INTRO_SILENCE_TRIM_MS = 10_000L;
    public static final double TEMPO_HOLD_FRACTION = 0.35;

    private CrossfadeMath() {}

    /**
     * Computes the starting playback speed for the incoming track so its tempo locks onto
     * the outgoing track within a safe ±8% window (with half/double-time folding).
     * Falls back to {@code baseSpeed} when either track lacks reliable BPM confidence.
     */
    public static float computeTempoMatchSpeed(
            double outBpm,
            double outConf,
            double inBpm,
            double inConf,
            float baseSpeed
    ) {
        float safeBase = AudioQualityConfig.clampSpeed(baseSpeed);
        if (!Double.isFinite(outBpm) || !Double.isFinite(inBpm)
                || !Double.isFinite(outConf) || !Double.isFinite(inConf)) {
            return safeBase;
        }
        if (outBpm < SmartTempoAnalyzer.MIN_VALID_BPM
                || outBpm > SmartTempoAnalyzer.MAX_VALID_BPM
                || inBpm < SmartTempoAnalyzer.MIN_VALID_BPM
                || inBpm > SmartTempoAnalyzer.MAX_VALID_BPM) {
            return safeBase;
        }
        if (outConf < SmartTempoAnalyzer.MIN_RELIABLE_CONFIDENCE
                || inConf < SmartTempoAnalyzer.MIN_RELIABLE_CONFIDENCE) {
            return safeBase;
        }

        double[] candidates = new double[] { inBpm, inBpm * 2.0, inBpm * 0.5 };
        double bestRatio = 1.0;
        double bestDist = Double.POSITIVE_INFINITY;
        for (double cand : candidates) {
            if (cand <= 0.0) continue;
            double ratio = outBpm / cand;
            double dist = Math.abs(ratio - 1.0);
            if (dist < bestDist) {
                bestDist = dist;
                bestRatio = ratio;
            }
        }

        if (bestRatio < MIN_TEMPO_MATCH_RATIO || bestRatio > MAX_TEMPO_MATCH_RATIO) {
            return safeBase;
        }
        return AudioQualityConfig.clampSpeed(safeBase * bestRatio);
    }

    /**
     * Holds the matched tempo through the first 35% of the blend, then eases smoothly
     * back to the listener's normal playback speed using a cosine curve.
     */
    public static float interpolatePlaybackSpeed(double progress, float startSpeed, float targetSpeed) {
        float safeStart = AudioQualityConfig.clampSpeed(startSpeed);
        float safeTarget = AudioQualityConfig.clampSpeed(targetSpeed);
        if (Math.abs(safeStart - safeTarget) < 0.001f) {
            return safeTarget;
        }
        double p = clampUnit(progress);
        if (p <= TEMPO_HOLD_FRACTION) {
            return safeStart;
        }
        double t = (p - TEMPO_HOLD_FRACTION) / (1.0 - TEMPO_HOLD_FRACTION);
        double ease = 0.5 - 0.5 * Math.cos(t * Math.PI);
        return AudioQualityConfig.clampSpeed(safeStart + (safeTarget - safeStart) * ease);
    }

    /**
     * Trims trailing silence off the outgoing track duration so the crossfade overlaps
     * dead outro air cleanly. Caps the trimmed outro at 12 seconds for safety.
     */
    public static long effectiveDurationForOutroMs(long durationMs, long trailingSilenceStartMs) {
        if (durationMs <= MIN_TRACK_DURATION_MS) {
            return durationMs;
        }
        if (trailingSilenceStartMs > MIN_TRACK_DURATION_MS
                && trailingSilenceStartMs < durationMs
                && (durationMs - trailingSilenceStartMs) <= MAX_OUTRO_SILENCE_TRIM_MS) {
            return trailingSilenceStartMs;
        }
        return durationMs;
    }

    /**
     * Bounds incoming leading silence trim so short tracks are never skipped excessively.
     */
    public static long safeLeadingTrimMs(long leadingSilenceEndMs, long incomingDurationMs) {
        if (leadingSilenceEndMs <= 0L || leadingSilenceEndMs > MAX_INTRO_SILENCE_TRIM_MS) {
            return 0L;
        }
        if (incomingDurationMs > 0L && incomingDurationMs - leadingSilenceEndMs < 5_000L) {
            return 0L;
        }
        return leadingSilenceEndMs;
    }

    public static int smartCrossfadeSec(int baseSec, double tempoNorm, double energyNorm) {
        int clampedBase = AudioQualityConfig.clampCrossfadeSec(baseSec);
        if (clampedBase <= 0) return 0;
        double safeTempo = Double.isFinite(tempoNorm) ? clampUnit(tempoNorm) : 0.5;
        double safeEnergy = Double.isFinite(energyNorm) ? clampUnit(energyNorm) : 0.5;
        // High-tempo upbeat tracks blend tighter; chill/ambient tracks extend fade slightly.
        double scale = 1.15 - (safeTempo * 0.22 + safeEnergy * 0.16);
        int adjusted = (int) Math.round((double) clampedBase * scale);
        return Math.max(1, AudioQualityConfig.clampCrossfadeSec(adjusted));
    }

    public static long effectiveCrossfadeMs(long durationMs, int crossfadeSec) {
        int clampedSec = AudioQualityConfig.clampCrossfadeSec(crossfadeSec);
        if (clampedSec <= 0 || durationMs <= MIN_TRACK_DURATION_MS) {
            return 0L;
        }
        return Math.min(clampedSec * 1000L, durationMs / 2L);
    }

    public static long wallClockFadeMs(long effectiveMediaFadeMs, float playbackSpeed) {
        if (effectiveMediaFadeMs <= 0L) {
            return 0L;
        }
        float speed = AudioQualityConfig.clampSpeed(playbackSpeed);
        return Math.max(1L, Math.round((double) effectiveMediaFadeMs / (double) speed));
    }

    public static long prebufferLeadMs(long effectiveCrossfadeMs) {
        if (effectiveCrossfadeMs <= 0L) return 0L;
        return effectiveCrossfadeMs + STANDBY_PREBUFFER_EXTRA_MS;
    }

    public static boolean shouldPrebuffer(
            long positionMs,
            long durationMs,
            int crossfadeSec,
            boolean repeatOne,
            boolean hasNextItem
    ) {
        if (repeatOne || !hasNextItem || positionMs < MIN_PLAYED_BEFORE_PREBUFFER_MS) {
            return false;
        }
        long effectiveMs = effectiveCrossfadeMs(durationMs, crossfadeSec);
        if (effectiveMs <= 0L) return false;
        long remainingMs = durationMs - positionMs;
        return remainingMs > 0L && remainingMs <= prebufferLeadMs(effectiveMs);
    }

    public static boolean shouldStartCrossfade(
            long positionMs,
            long durationMs,
            int crossfadeSec,
            boolean repeatOne,
            boolean hasNextItem
    ) {
        if (repeatOne || !hasNextItem || positionMs < MIN_PLAYED_BEFORE_PREBUFFER_MS) {
            return false;
        }
        long effectiveMs = effectiveCrossfadeMs(durationMs, crossfadeSec);
        if (effectiveMs <= 0L) return false;
        long remainingMs = durationMs - positionMs;
        return remainingMs > 0L && remainingMs <= effectiveMs;
    }

    public static double computeProgress(long elapsedMs, long effectiveCrossfadeMs) {
        if (effectiveCrossfadeMs <= 0L) return 1.0;
        if (elapsedMs <= 0L) return 0.0;
        if (elapsedMs >= effectiveCrossfadeMs) return 1.0;
        return (double) elapsedMs / (double) effectiveCrossfadeMs;
    }

    public static float equalPowerFadeOut(double progress, float masterVolume) {
        double p = clampUnit(progress);
        float vol = clampVolume(masterVolume);
        return (float) (Math.cos(p * Math.PI * 0.5) * vol);
    }

    public static float equalPowerFadeIn(double progress, float masterVolume) {
        double p = clampUnit(progress);
        float vol = clampVolume(masterVolume);
        return (float) (Math.sin(p * Math.PI * 0.5) * vol);
    }

    private static double clampUnit(double value) {
        if (!Double.isFinite(value)) return 0.0;
        return Math.max(0.0, Math.min(1.0, value));
    }

    private static float clampVolume(float volume) {
        if (!Float.isFinite(volume)) return 1.0f;
        return Math.max(0.0f, Math.min(1.0f, volume));
    }
}
