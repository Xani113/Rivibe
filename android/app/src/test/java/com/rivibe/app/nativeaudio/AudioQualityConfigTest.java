package com.rivibe.app.nativeaudio;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNotEquals;

import org.junit.Test;

public class AudioQualityConfigTest {

    @Test
    public void targetBitrateForQuality_mapsAllTiersCorrectly() {
        assertEquals(320_000, AudioQualityConfig.targetBitrateForQuality("auto"));
        assertEquals(320_000, AudioQualityConfig.targetBitrateForQuality("HIGH"));
        assertEquals(320_000, AudioQualityConfig.targetBitrateForQuality("highest"));
        assertEquals(160_000, AudioQualityConfig.targetBitrateForQuality(" medium "));
        assertEquals(70_000, AudioQualityConfig.targetBitrateForQuality("LOW"));
        assertEquals(320_000, AudioQualityConfig.targetBitrateForQuality(null));
        assertEquals(320_000, AudioQualityConfig.targetBitrateForQuality("unexpected"));
    }

    @Test
    public void normalizeCountryCode_respectsIso2AndAutoFallback() {
        assertEquals("IN", AudioQualityConfig.normalizeCountryCode(" in ", "US"));
        assertEquals("GB", AudioQualityConfig.normalizeCountryCode("AUTO", "gb"));
        assertEquals("JP", AudioQualityConfig.normalizeCountryCode("", "jp"));
        assertEquals("US", AudioQualityConfig.normalizeCountryCode("invalid", ""));
        assertEquals("", AudioQualityConfig.normalizeStoredCountry("AUTO"));
        assertEquals("DE", AudioQualityConfig.normalizeStoredCountry("de"));
    }

    @Test
    public void clampingHelpers_boundInvalidAndOutOfRangeValues() {
        assertEquals(0, AudioQualityConfig.clampCrossfadeSec(-3));
        assertEquals(12, AudioQualityConfig.clampCrossfadeSec(30));

        assertEquals(0.5f, AudioQualityConfig.clampSpeed(0.1), 0.0001f);
        assertEquals(2.0f, AudioQualityConfig.clampSpeed(3.5), 0.0001f);
        assertEquals(1.0f, AudioQualityConfig.clampSpeed(Double.NaN), 0.0001f);

        assertEquals(0.5f, AudioQualityConfig.clampPitchRatio(0.2), 0.0001f);
        assertEquals(1.0f, AudioQualityConfig.clampPitchRatio(-1.0), 0.0001f);
        assertEquals(2.0f, AudioQualityConfig.clampPitchRatio(4.0), 0.0001f);
        assertEquals(1.0f, AudioQualityConfig.clampPitchRatio(Double.POSITIVE_INFINITY), 0.0001f);

        assertEquals(0, AudioQualityConfig.clampLoudnessGainMb(-50));
        assertEquals(600, AudioQualityConfig.clampLoudnessGainMb(1200));
    }

    @Test
    public void audioEngineConfig_normalizesAndImplementsEquality() {
        AudioQualityConfig.AudioEngineConfig a = new AudioQualityConfig.AudioEngineConfig(
                15, true, true, true, "medium", 1.25f, 1.0f, "in"
        );
        AudioQualityConfig.AudioEngineConfig b = new AudioQualityConfig.AudioEngineConfig(
                12, true, true, true, "MEDIUM", 1.25f, 1.0f, "IN"
        );
        AudioQualityConfig.AudioEngineConfig c = AudioQualityConfig.AudioEngineConfig.defaults();

        assertEquals(a, b);
        assertEquals(a.hashCode(), b.hashCode());
        assertNotEquals(a, c);
        assertEquals(12, a.crossfadeSec);
        assertEquals("MEDIUM", a.audioQuality);
        assertEquals("IN", a.contentCountry);
    }

    @Test
    public void bassBoostAndReverbPreset_clampAndParticipateInConfigEquality() {
        assertEquals(0, AudioQualityConfig.clampBassBoostStrength(-50));
        assertEquals(1000, AudioQualityConfig.clampBassBoostStrength(2500));
        assertEquals(0, AudioQualityConfig.clampReverbPreset(-1));
        assertEquals(6, AudioQualityConfig.clampReverbPreset(99));

        AudioQualityConfig.AudioEngineConfig fx = new AudioQualityConfig.AudioEngineConfig(
                4, true, false, true, "HIGH", 0.85f, 0.88f, "US", 650, 4
        );
        assertEquals(650, fx.bassBoostStrength);
        assertEquals(4, fx.reverbPreset);
        assertEquals(false, fx.smartCrossfade);
        assertNotEquals(AudioQualityConfig.AudioEngineConfig.defaults(), fx);

        AudioQualityConfig.AudioEngineConfig smart = new AudioQualityConfig.AudioEngineConfig(
                4, true, false, true, "HIGH", 0.85f, 0.88f, "US", 650, 4, true
        );
        assertEquals(true, smart.smartCrossfade);
        assertNotEquals(fx, smart);
    }
}
