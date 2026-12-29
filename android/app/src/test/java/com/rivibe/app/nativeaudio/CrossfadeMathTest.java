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

    @Test
    public void computeTempoMatchSpeed_matchesWithinEightPercentAndFoldsOctaves() {
        // 120 BPM outgoing, 125 BPM incoming -> ratio 0.96 (-4%)
        float matched = CrossfadeMath.computeTempoMatchSpeed(120.0, 0.8, 125.0, 0.8, 1.0f);
        assertEquals(0.96f, matched, 0.002f);

        // Respects listener's base speed (e.g. 1.1x)
        float scaled = CrossfadeMath.computeTempoMatchSpeed(120.0, 0.8, 125.0, 0.8, 1.1f);
        assertEquals(1.1f * 0.96f, scaled, 0.003f);

        // Half/double-time folding: 126 BPM outgoing vs 63 BPM incoming -> 63*2 = 126 -> ratio 1.0
        float folded = CrossfadeMath.computeTempoMatchSpeed(126.0, 0.8, 63.0, 0.8, 1.0f);
        assertEquals(1.0f, folded, 0.002f);

        // Outside ±8% window (120 -> 140 BPM = 0.857) falls back to baseSpeed
        assertEquals(1.0f, CrossfadeMath.computeTempoMatchSpeed(120.0, 0.8, 140.0, 0.8, 1.0f), 0.0001f);

        // Low confidence falls back to baseSpeed
        assertEquals(1.0f, CrossfadeMath.computeTempoMatchSpeed(120.0, 0.15, 125.0, 0.8, 1.0f), 0.0001f);
        assertEquals(1.0f, CrossfadeMath.computeTempoMatchSpeed(120.0, 0.8, 125.0, 0.25, 1.0f), 0.0001f);
    }

    @Test
    public void interpolatePlaybackSpeed_holdsThenEasesSmoothly() {
        assertEquals(0.95f, CrossfadeMath.interpolatePlaybackSpeed(0.0, 0.95f, 1.0f), 0.0001f);
        assertEquals(0.95f, CrossfadeMath.interpolatePlaybackSpeed(0.30, 0.95f, 1.0f), 0.0001f);
        float mid = CrossfadeMath.interpolatePlaybackSpeed(0.675, 0.95f, 1.0f);
        assertTrue("Midpoint should sit halfway between 0.95 and 1.0, got " + mid, mid > 0.97f && mid < 0.98f);
        assertEquals(1.0f, CrossfadeMath.interpolatePlaybackSpeed(1.0, 0.95f, 1.0f), 0.0001f);
    }

    @Test
    public void silenceTrimHelpers_enforceSafetyCaps() {
        assertEquals(176_000L, CrossfadeMath.effectiveDurationForOutroMs(180_000L, 176_000L));
        // Over 12s silence cap -> keep full duration
        assertEquals(180_000L, CrossfadeMath.effectiveDurationForOutroMs(180_000L, 160_000L));
        // Invalid trailing start -> keep full duration
        assertEquals(180_000L, CrossfadeMath.effectiveDurationForOutroMs(180_000L, 0L));

        assertEquals(2_200L, CrossfadeMath.safeLeadingTrimMs(2_200L, 180_000L));
        assertEquals(0L, CrossfadeMath.safeLeadingTrimMs(12_000L, 180_000L));
        assertEquals(0L, CrossfadeMath.safeLeadingTrimMs(4_000L, 6_000L));
    }
}
