package com.rivibe.app.nativeaudio;

/**
 * Pure-Java smoothstep volume ramp math for manual song switches
 * (fade out outgoing song -> switch -> wait until incoming starts -> swell in).
 * Strictly for song switching; pause/play remain instant.
 */
public final class SwitchFadeMath {

    public static final long DEFAULT_OUT_MS = 420L;
    public static final long DEFAULT_IN_MS = 720L;
    public static final long START_WAIT_MS = 4_500L;
    public static final long FRAME_MS = 16L;
    private static final double PERCEPTUAL_POWER = 1.75;

    private SwitchFadeMath() {}

    public static float smoothstep(double x) {
        double c = clampUnit(x);
        return (float) (c * c * (3.0 - 2.0 * c));
    }

    public static double computeProgress(long elapsedMs, long durationMs) {
        if (durationMs <= 0L) return 1.0;
        if (elapsedMs <= 0L) return 0.0;
        if (elapsedMs >= durationMs) return 1.0;
        return (double) elapsedMs / (double) durationMs;
    }

    public static float fadeOutGain(double progress, float fromGain) {
        float start = clampUnitFloat(fromGain);
        float linearTail = Math.max(0.0f, 1.0f - smoothstep(progress));
        float perceptual = (float) Math.pow(linearTail, PERCEPTUAL_POWER);
        return start * perceptual;
    }

    public static float fadeInGain(double progress, float fromGain) {
        float start = clampUnitFloat(fromGain);
        float s = smoothstep(progress);
        float perceptual = (float) Math.pow(s, PERCEPTUAL_POWER);
        return start + (1.0f - start) * perceptual;
    }

    public static float scaledVolume(float normalizedGain, float masterVolume) {
        float g = clampUnitFloat(normalizedGain);
        float m = Float.isFinite(masterVolume) ? Math.max(0.0f, Math.min(1.0f, masterVolume)) : 1.0f;
        return g * m;
    }

    public static float resolveActiveVolume(
            boolean switchFadeActive,
            float switchFadeGain,
            float masterVolume
    ) {
        if (!switchFadeActive) {
            return Float.isFinite(masterVolume) ? Math.max(0.0f, Math.min(1.0f, masterVolume)) : 1.0f;
        }
        return scaledVolume(switchFadeGain, masterVolume);
    }

    public static boolean shouldStartFade(
            boolean isFadeIdle,
            boolean isCrossfading,
            boolean playWhenReady,
            boolean isPlaying
    ) {
        if (isCrossfading) return false;
        return !isFadeIdle || (playWhenReady && isPlaying);
    }

    public static boolean shouldExecuteImmediatelyOnSwitch(boolean fadingOut, boolean waitingStart) {
        return fadingOut || waitingStart;
    }

    private static double clampUnit(double value) {
        if (!Double.isFinite(value)) return 0.0;
        return Math.max(0.0, Math.min(1.0, value));
    }

    private static float clampUnitFloat(float value) {
        if (!Float.isFinite(value)) return 1.0f;
        return Math.max(0.0f, Math.min(1.0f, value));
    }
}
