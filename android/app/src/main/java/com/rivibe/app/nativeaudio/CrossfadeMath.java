package com.rivibe.app.nativeaudio;

/**
 * Pure-Java crossfade timing and equal-power gain calculations.
 * Kept free of Android/Media3 imports so it runs directly under JVM unit tests.
 */
public final class CrossfadeMath {

    public static final long MIN_TRACK_DURATION_MS = 2_000L;
    public static final long MIN_PLAYED_BEFORE_PREBUFFER_MS = 1_500L;
    public static final long STANDBY_PREBUFFER_EXTRA_MS = 6_000L;

    private CrossfadeMath() {}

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
