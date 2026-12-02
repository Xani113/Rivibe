package com.rivibe.app.nativeaudio;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

public class CrossfadeMathTest {

    @Test
    public void effectiveCrossfadeMs_handlesShortTracksAndBounds() {
        assertEquals(0L, CrossfadeMath.effectiveCrossfadeMs(200_000L, 0));
        assertEquals(0L, CrossfadeMath.effectiveCrossfadeMs(1_800L, 6));
        assertEquals(3_000L, CrossfadeMath.effectiveCrossfadeMs(6_000L, 8));
        assertEquals(5_000L, CrossfadeMath.effectiveCrossfadeMs(180_000L, 5));
        assertEquals(12_000L, CrossfadeMath.effectiveCrossfadeMs(180_000L, 20));
    }

    @Test
    public void wallClockFadeMs_scalesByPlaybackSpeedAndGuardsInvalidSpeeds() {
        assertEquals(0L, CrossfadeMath.wallClockFadeMs(0L, 1.5f));
        assertEquals(3_333L, CrossfadeMath.wallClockFadeMs(5_000L, 1.5f));
        assertEquals(2_500L, CrossfadeMath.wallClockFadeMs(5_000L, 2.0f));
        assertEquals(10_000L, CrossfadeMath.wallClockFadeMs(5_000L, 0.5f));
        // Invalid / non-finite speeds fall back to clamped bounds (NaN -> 1.0x, negative -> 0.5x)
        assertEquals(5_000L, CrossfadeMath.wallClockFadeMs(5_000L, Float.NaN));
        assertEquals(5_000L, CrossfadeMath.wallClockFadeMs(5_000L, Float.POSITIVE_INFINITY));
        assertEquals(10_000L, CrossfadeMath.wallClockFadeMs(5_000L, -1.0f));
    }

    @Test
    public void prebufferAndStartTriggers_respectEligibilityAndWindows() {
        long duration = 120_000L;
        int fadeSec = 5; // effective 5000ms, prebuffer lead 11000ms

        // Too early in track (< 1500ms)
        assertFalse(CrossfadeMath.shouldPrebuffer(500L, duration, fadeSec, false, true));
        // Outside prebuffer window
        assertFalse(CrossfadeMath.shouldPrebuffer(90_000L, duration, fadeSec, false, true));
        // Inside prebuffer window (remaining 9s <= 11s)
        assertTrue(CrossfadeMath.shouldPrebuffer(111_000L, duration, fadeSec, false, true));
        assertFalse(CrossfadeMath.shouldStartCrossfade(111_000L, duration, fadeSec, false, true));
        // Inside fade window (remaining 4.5s <= 5s)
        assertTrue(CrossfadeMath.shouldStartCrossfade(115_500L, duration, fadeSec, false, true));
        // Suppressed by repeatOne or missing next item
        assertFalse(CrossfadeMath.shouldPrebuffer(111_000L, duration, fadeSec, true, true));
        assertFalse(CrossfadeMath.shouldPrebuffer(111_000L, duration, fadeSec, false, false));
        assertFalse(CrossfadeMath.shouldStartCrossfade(115_500L, duration, fadeSec, true, true));
    }

    @Test
    public void equalPowerCurve_maintainsConstantPowerAndRespectsMasterVolume() {
        assertEquals(0.8f, CrossfadeMath.equalPowerFadeOut(0.0, 0.8f), 0.0001f);
        assertEquals(0.0f, CrossfadeMath.equalPowerFadeIn(0.0, 0.8f), 0.0001f);
        assertEquals(0.0f, CrossfadeMath.equalPowerFadeOut(1.0, 0.8f), 0.0001f);
        assertEquals(0.8f, CrossfadeMath.equalPowerFadeIn(1.0, 0.8f), 0.0001f);

        float outMid = CrossfadeMath.equalPowerFadeOut(0.5, 1.0f);
        float inMid = CrossfadeMath.equalPowerFadeIn(0.5, 1.0f);
        assertEquals(1.0f, outMid * outMid + inMid * inMid, 0.0001f);

        assertEquals(0.0, CrossfadeMath.computeProgress(-100L, 5000L), 0.0001);
        assertEquals(0.5, CrossfadeMath.computeProgress(2500L, 5000L), 0.0001);
        assertEquals(1.0, CrossfadeMath.computeProgress(6000L, 5000L), 0.0001);
    }

    @Test
    public void stateMachine_transitionsAndCancelsCleanly() {
        CrossfadeStateMachine sm = new CrossfadeStateMachine();
        assertTrue(sm.isIdle());

        assertTrue(sm.beginPrepare("yt-next-1"));
        assertTrue(sm.isPreparing());
        assertFalse(sm.shouldCancelForNextChange("yt-next-1"));
        assertTrue(sm.shouldCancelForNextChange("yt-next-2"));

        assertTrue(sm.beginCrossfade(1000L, 5000L));
        assertTrue(sm.isCrossfading());
        assertFalse(sm.shouldCancelForCrossfadeSetting(5, 5));
        assertTrue(sm.shouldCancelForCrossfadeSetting(8, 5));
        assertTrue(sm.shouldCancelForCrossfadeSetting(0, 5));

        sm.completeHandoff();
        assertTrue(sm.isIdle());
        assertNull(sm.getPreparedNextMediaId());
    }

    @Test
    public void smartCrossfadeSec_adaptsDurationToTempoAndEnergy() {
        assertEquals(0, CrossfadeMath.smartCrossfadeSec(0, 0.9, 0.9));
        int chillFade = CrossfadeMath.smartCrossfadeSec(6, 0.1, 0.1);
        int clubFade = CrossfadeMath.smartCrossfadeSec(6, 0.95, 0.95);
        assertTrue(chillFade >= clubFade);
        assertTrue(clubFade >= 1 && chillFade <= AudioQualityConfig.MAX_CROSSFADE_SEC);
    }
}
