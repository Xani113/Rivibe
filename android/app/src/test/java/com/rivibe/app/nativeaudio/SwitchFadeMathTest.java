package com.rivibe.app.nativeaudio;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

public class SwitchFadeMathTest {

    @Test
    public void smoothstep_followsEaseInOutSCurve() {
        assertEquals(0.0f, SwitchFadeMath.smoothstep(-0.5), 0.0001f);
        assertEquals(0.0f, SwitchFadeMath.smoothstep(0.0), 0.0001f);
        assertEquals(0.5f, SwitchFadeMath.smoothstep(0.5), 0.0001f);
        assertEquals(1.0f, SwitchFadeMath.smoothstep(1.0), 0.0001f);
        assertEquals(1.0f, SwitchFadeMath.smoothstep(1.5), 0.0001f);

        // S-curve starts slower and ends slower than linear.
        assertTrue(SwitchFadeMath.smoothstep(0.2) < 0.2f);
        assertTrue(SwitchFadeMath.smoothstep(0.8) > 0.8f);
    }

    @Test
    public void fadeOutAndFadeIn_respectStartingGainAndBounds() {
        assertEquals(1.0f, SwitchFadeMath.fadeOutGain(0.0, 1.0f), 0.0001f);
        float outMid = SwitchFadeMath.fadeOutGain(0.5, 1.0f);
        assertEquals(0.5f, outMid, 0.0001f);
        assertEquals(0.0f, SwitchFadeMath.fadeOutGain(1.0, 1.0f), 0.0001f);
        assertEquals(0.35f, SwitchFadeMath.fadeOutGain(0.5, 0.7f), 0.0001f);

        assertEquals(0.0f, SwitchFadeMath.fadeInGain(0.0, 0.0f), 0.0001f);
        float inMid = SwitchFadeMath.fadeInGain(0.5, 0.0f);
        assertEquals(0.5f, inMid, 0.0001f);
        assertEquals(1.0f, SwitchFadeMath.fadeInGain(1.0, 0.0f), 0.0001f);
        assertEquals(0.7f, SwitchFadeMath.fadeInGain(0.5, 0.4f), 0.0001f);
    }

    @Test
    public void blendGains_followSinSquaredAndCosSquaredIdentity() {
        assertEquals(0.0f, SwitchFadeMath.blendInGain(0.0), 0.0001f);
        assertEquals(0.5f, SwitchFadeMath.blendInGain(0.5), 0.0001f);
        assertEquals(1.0f, SwitchFadeMath.blendInGain(1.0), 0.0001f);

        assertEquals(1.0f, SwitchFadeMath.blendOutGain(0.0, 1.0f), 0.0001f);
        assertEquals(0.5f, SwitchFadeMath.blendOutGain(0.5, 1.0f), 0.0001f);
        assertEquals(0.0f, SwitchFadeMath.blendOutGain(1.0, 1.0f), 0.0001f);

        for (double p = 0.0; p <= 1.0; p += 0.1) {
            float sum = SwitchFadeMath.blendInGain(p) + SwitchFadeMath.blendOutGain(p, 1.0f);
            assertEquals(1.0f, sum, 0.0002f);
        }
        assertEquals(0.3f, SwitchFadeMath.blendOutGain(0.5, 0.6f), 0.0001f);
    }

    @Test
    public void advanceHeardMs_tracksRealPlaybackProgressAndStalls() {
        // Normal playback steps by moved position adjusted for speed.
        assertEquals(116L, SwitchFadeMath.advanceHeardMs(100L, 16L, 16L, 1.0f, true));
        assertEquals(116L, SwitchFadeMath.advanceHeardMs(100L, 32L, 16L, 2.0f, true));
        // Buffer stall (0 movedMs) adds 0 even though wallMs passed.
        assertEquals(100L, SwitchFadeMath.advanceHeardMs(100L, 0L, 50L, 1.0f, true));
        // Seek jump while playing falls back to wallMs; when paused, holds at 0.
        assertEquals(120L, SwitchFadeMath.advanceHeardMs(100L, 15_000L, 20L, 1.0f, true));
        assertEquals(100L, SwitchFadeMath.advanceHeardMs(100L, 15_000L, 20L, 1.0f, false));
    }

    @Test
    public void scaledVolume_clampsMasterAndHandlesNonFinite() {
        assertEquals(0.4f, SwitchFadeMath.scaledVolume(0.5f, 0.8f), 0.0001f);
        assertEquals(0.0f, SwitchFadeMath.scaledVolume(0.0f, 0.8f), 0.0001f);
        assertEquals(0.5f, SwitchFadeMath.scaledVolume(0.5f, Float.NaN), 0.0001f);
        assertEquals(1.0f, SwitchFadeMath.scaledVolume(Float.NaN, 1.0f), 0.0001f);
    }

    @Test
    public void resolveActiveVolume_preservesZeroDuringWaitAndRestoresWhenIdle() {
        assertEquals(0.0f, SwitchFadeMath.resolveActiveVolume(true, 0.0f, 0.85f), 0.0001f);
        assertEquals(0.425f, SwitchFadeMath.resolveActiveVolume(true, 0.5f, 0.85f), 0.0001f);
        assertEquals(0.85f, SwitchFadeMath.resolveActiveVolume(false, 0.0f, 0.85f), 0.0001f);
        assertEquals(1.0f, SwitchFadeMath.resolveActiveVolume(false, 0.0f, 1.5f), 0.0001f);
    }

    @Test
    public void startAndRapidPressGuards_coverActiveDelegatesAndWaitingState() {
        assertTrue(SwitchFadeMath.shouldStartFade(true, false, true, true));
        assertFalse(SwitchFadeMath.shouldStartFade(true, false, true, false));
        assertFalse(SwitchFadeMath.shouldStartFade(true, false, false, true));
        assertFalse(SwitchFadeMath.shouldStartFade(true, true, true, true));
        assertTrue(SwitchFadeMath.shouldStartFade(false, false, true, false));

        assertTrue(SwitchFadeMath.shouldStartBlendSkip(true, false, true, true));
        assertFalse(SwitchFadeMath.shouldStartBlendSkip(false, false, true, true));
        assertFalse(SwitchFadeMath.shouldStartBlendSkip(true, true, true, true));
        assertFalse(SwitchFadeMath.shouldStartBlendSkip(true, false, true, false));

        assertTrue(SwitchFadeMath.shouldExecuteImmediatelyOnSwitch(true, false));
        assertTrue(SwitchFadeMath.shouldExecuteImmediatelyOnSwitch(false, true));
        assertFalse(SwitchFadeMath.shouldExecuteImmediatelyOnSwitch(false, false));
    }
}
