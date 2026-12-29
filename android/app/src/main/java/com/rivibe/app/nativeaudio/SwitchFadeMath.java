package com.rivibe.app.nativeaudio;

/**
 * Pure-Java smoothstep & dual-player equal-gain S-curve math matching Mochy's transitions:
 * - Dual-player blend skips overlap outgoing and incoming ExoPlayers using sin^2 / cos^2 curves
 *   stepped by actual heard playback time.
 * - Single-player fallback smoothly fades out -> waits for real playback -> swells in.
 */
public final class SwitchFadeMath {

    public static final long DEFAULT_OUT_MS = 1_000L;
    public static final long DEFAULT_IN_MS = 1_000L;
    public static final long DEFAULT_BLEND_MS = 2_000L;
    public static final long START_WAIT_MS = 6_000L;
    public static final long FRAME_MS = 16L;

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
        return start * (1.0f - smoothstep(progress));
    }

    public static float fadeInGain(double progress, float fromGain) {
        float start = clampUnitFloat(fromGain);
        return start + (1.0f - start) * smoothstep(progress);
    }

    /**
     * Mochy-style equal-gain S-curve incoming level: sin^2(progress * pi / 2).
     * Combined with blendOutGain(progress, 1.0), sin^2 + cos^2 == 1.0 at every step.
     */
    public static float blendInGain(double progress) {
        double angle = clampUnit(progress) * (Math.PI / 2.0);
        double s = Math.sin(angle);
        return (float) (s * s);
    }

    /**
     * Mochy-style equal-gain S-curve outgoing level: startGain * cos^2(progress * pi / 2).
     */
    public static float blendOutGain(double progress, float startGain) {
        float start = clampUnitFloat(startGain);
        double angle = clampUnit(progress) * (Math.PI / 2.0);
        double c = Math.cos(angle);
        return start * (float) (c * c);
    }

    /**
     * Advances transition time by the incoming player's actual heard playback progress
     * (falling back to wall time only on seeks while actively playing, or 0 when stalled/paused).
     */
    public static long advanceHeardMs(
            long currentHeardMs,
            long movedPosMs,
            long wallMs,
            float speed,
            boolean isPlaying
    ) {
        long safeHeard = Math.max(0L, currentHeardMs);
        long safeWall = Math.max(0L, wallMs);
        float safeSpeed = (Float.isFinite(speed) && speed > 0.0f) ? speed : 1.0f;
        if (movedPosMs >= 0L && movedPosMs <= (safeWall * 4L + 250L)) {
            return safeHeard + Math.round(movedPosMs / (double) safeSpeed);
        }
        if (isPlaying) {
            return safeHeard + safeWall;
        }
        return safeHeard;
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

    public static boolean shouldStartBlendSkip(
            boolean onExoPrimary,
            boolean isCrossfading,
            boolean playWhenReady,
            boolean isAudible
    ) {
        return onExoPrimary && !isCrossfading && playWhenReady && isAudible;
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
