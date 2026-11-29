package com.rivibe.app.nativeaudio;

import java.util.Objects;

/**
 * Pure-Java deterministic state machine for dual-player crossfade transitions.
 */
public final class CrossfadeStateMachine {

    public enum Phase {
        IDLE,
        PREPARING_STANDBY,
        CROSSFADING
    }

    private Phase phase = Phase.IDLE;
    private String preparedNextMediaId;
    private long fadeStartElapsedMs;
    private long effectiveFadeMs;

    public Phase getPhase() {
        return phase;
    }

    public boolean isIdle() {
        return phase == Phase.IDLE;
    }

    public boolean isPreparing() {
        return phase == Phase.PREPARING_STANDBY;
    }

    public boolean isCrossfading() {
        return phase == Phase.CROSSFADING;
    }

    public String getPreparedNextMediaId() {
        return preparedNextMediaId;
    }

    public long getFadeStartElapsedMs() {
        return fadeStartElapsedMs;
    }

    public long getEffectiveFadeMs() {
        return effectiveFadeMs;
    }

    public boolean beginPrepare(String nextMediaId) {
        if (nextMediaId == null || nextMediaId.isEmpty()) return false;
        this.phase = Phase.PREPARING_STANDBY;
        this.preparedNextMediaId = nextMediaId;
        this.fadeStartElapsedMs = 0L;
        this.effectiveFadeMs = 0L;
        return true;
    }

    public boolean beginCrossfade(long startElapsedMs, long effectiveFadeMs) {
        if (phase != Phase.PREPARING_STANDBY || effectiveFadeMs <= 0L) {
            return false;
        }
        this.phase = Phase.CROSSFADING;
        this.fadeStartElapsedMs = startElapsedMs;
        this.effectiveFadeMs = effectiveFadeMs;
        return true;
    }

    public boolean shouldCancelForNextChange(String currentNextMediaId) {
        if (phase == Phase.IDLE) return false;
        return !Objects.equals(preparedNextMediaId, currentNextMediaId);
    }

    public boolean shouldCancelForCrossfadeSetting(int newCrossfadeSec, int previousCrossfadeSec) {
        if (phase == Phase.IDLE) return false;
        if (newCrossfadeSec <= 0) return true;
        return phase == Phase.CROSSFADING && newCrossfadeSec != previousCrossfadeSec;
    }

    public void cancel() {
        this.phase = Phase.IDLE;
        this.preparedNextMediaId = null;
        this.fadeStartElapsedMs = 0L;
        this.effectiveFadeMs = 0L;
    }

    public void completeHandoff() {
        cancel();
    }
}
