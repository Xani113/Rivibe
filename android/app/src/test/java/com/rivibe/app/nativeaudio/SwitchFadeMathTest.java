package com.rivibe.app.nativeaudio;

import static org.junit.Assert.assertEquals;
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
        assertEquals(0.5f, SwitchFadeMath.fadeOutGain(0.5, 1.0f), 0.0001f);
        assertEquals(0.0f, SwitchFadeMath.fadeOutGain(1.0, 1.0f), 0.0001f);
        assertEquals(0.35f, SwitchFadeMath.fadeOutGain(0.5, 0.7f), 0.0001f);

        assertEquals(0.0f, SwitchFadeMath.fadeInGain(0.0, 0.0f), 0.0001f);
        assertEquals(0.5f, SwitchFadeMath.fadeInGain(0.5, 0.0f), 0.0001f);
        assertEquals(1.0f, SwitchFadeMath.fadeInGain(1.0, 0.0f), 0.0001f);
        assertEquals(0.7f, SwitchFadeMath.fadeInGain(0.5, 0.4f), 0.0001f);
    }

    @Test
    public void scaledVolume_clampsMasterAndHandlesNonFinite() {
        assertEquals(0.4f, SwitchFadeMath.scaledVolume(0.5f, 0.8f), 0.0001f);
        assertEquals(0.0f, SwitchFadeMath.scaledVolume(0.0f, 0.8f), 0.0001f);
        assertEquals(0.5f, SwitchFadeMath.scaledVolume(0.5f, Float.NaN), 0.0001f);
        assertEquals(1.0f, SwitchFadeMath.scaledVolume(Float.NaN, 1.0f), 0.0001f);
    }
}
