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
        assertEquals(0.2973f, outMid, 0.001f);
        assertTrue(outMid < 0.5f);
        assertEquals(0.0f, SwitchFadeMath.fadeOutGain(1.0, 1.0f), 0.0001f);
        assertEquals(outMid * 0.7f, SwitchFadeMath.fadeOutGain(0.5, 0.7f), 0.0001f);

        assertEquals(0.0f, SwitchFadeMath.fadeInGain(0.0, 0.0f), 0.0001f);
        float inMid = SwitchFadeMath.fadeInGain(0.5, 0.0f);
        assertEquals(0.2973f, inMid, 0.001f);
        assertTrue(inMid < 0.5f);
        assertEquals(1.0f, SwitchFadeMath.fadeInGain(1.0, 0.0f), 0.0001f);
        assertEquals(0.4f + 0.6f * inMid, SwitchFadeMath.fadeInGain(0.5, 0.4f), 0.0001f);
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

        assertTrue(SwitchFadeMath.shouldExecuteImmediatelyOnSwitch(true, false));
        assertTrue(SwitchFadeMath.shouldExecuteImmediatelyOnSwitch(false, true));
        assertFalse(SwitchFadeMath.shouldExecuteImmediatelyOnSwitch(false, false));
    }
}
