package com.rivibe.app.nativeaudio;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

public class SmartTempoAnalyzerTest {

    private static double[] buildPulseEnvelope(
            double bpm,
            double frameDurationMs,
            int totalFrames,
            int leadingSilentFrames,
            int trailingSilentFrames
    ) {
        double[] rms = new double[totalFrames];
        double periodFrames = (60_000.0 / bpm) / frameDurationMs;
        int endFrame = totalFrames - trailingSilentFrames;
        for (int i = leadingSilentFrames; i < endFrame; i++) {
            double posInBeat = (i - leadingSilentFrames) % periodFrames;
            // Sharp transient kick/clap spike followed by gentle sustain.
            double val = posInBeat < 2.0 ? 0.36 : 0.08 * Math.exp(-posInBeat * 0.25) + 0.04;
            rms[i] = val;
        }
        return rms;
    }

    @Test
    public void analyzeSegments_detects120BpmWithReliableConfidence() {
        double frameMs = 25.0;
        double[] rms = buildPulseEnvelope(120.0, frameMs, 480, 0, 0); // 12s
        SmartTempoAnalyzer.TrackTempoAnalysis analysis =
                SmartTempoAnalyzer.analyzeSegments(rms, rms, frameMs, 12_000L);

        assertTrue("Expected reliable BPM estimate, got " + analysis, analysis.isReliable());
        assertEquals(120.0, analysis.bpm, 3.0);
        assertTrue(analysis.energyNorm > 0.1 && analysis.energyNorm <= 1.0);
    }

    @Test
    public void analyzeSegments_detects96BpmWithReliableConfidence() {
        double frameMs = 25.0;
        double[] rms = buildPulseEnvelope(96.0, frameMs, 520, 0, 0); // 13s
        SmartTempoAnalyzer.TrackTempoAnalysis analysis =
                SmartTempoAnalyzer.analyzeSegments(rms, rms, frameMs, 13_000L);

        assertTrue("Expected reliable BPM estimate, got " + analysis, analysis.isReliable());
        assertEquals(96.0, analysis.bpm, 3.5);
    }

    @Test
    public void analyzeSegments_detectsLeadingAndTrailingSilence() {
        double frameMs = 25.0;
        // 2.0s leading silence (80 frames), 10s pulse, 1.5s trailing silence (60 frames)
        double[] intro = buildPulseEnvelope(124.0, frameMs, 560, 80, 0);
        double[] outro = buildPulseEnvelope(124.0, frameMs, 560, 0, 60);
        long totalDurationMs = 180_000L;

        SmartTempoAnalyzer.TrackTempoAnalysis analysis =
                SmartTempoAnalyzer.analyzeSegments(intro, outro, frameMs, totalDurationMs);

        assertEquals(2_000L, analysis.leadingSilenceEndMs);
        assertTrue(
                "Expected trailing silence near 178500ms, got " + analysis.trailingSilenceStartMs,
                Math.abs(analysis.trailingSilenceStartMs - 178_500L) <= 100L
        );
    }

    @Test
    public void analyzeSegments_handlesSilenceAndEmptyInputsGracefully() {
        SmartTempoAnalyzer.TrackTempoAnalysis empty =
                SmartTempoAnalyzer.analyzeSegments(new double[0], new double[0], 25.0, 0L);
        assertFalse(empty.isReliable());
        assertEquals(0L, empty.leadingSilenceEndMs);
        assertEquals(0L, empty.trailingSilenceStartMs);

        double[] flatSilence = new double[400];
        SmartTempoAnalyzer.TrackTempoAnalysis silent =
                SmartTempoAnalyzer.analyzeSegments(flatSilence, flatSilence, 25.0, 10_000L);
        assertFalse(silent.isReliable());
        assertEquals(0.0, silent.bpm, 0.001);
        assertEquals(0L, silent.leadingSilenceEndMs);
        assertEquals(0L, silent.trailingSilenceStartMs);
    }

    @Test
    public void analyzePcm16_computesRmsAndDetectsBeat() {
        int sampleRate = 8_000;
        int totalSeconds = 8;
        short[] samples = new short[sampleRate * totalSeconds];
        int beatInterval = sampleRate / 2; // 120 BPM
        for (int i = 0; i < samples.length; i++) {
            int offset = i % beatInterval;
            double amp = offset < 320 ? 18_000.0 : 1_800.0;
            samples[i] = (short) (Math.sin(2.0 * Math.PI * 100.0 * i / sampleRate) * amp);
        }

        SmartTempoAnalyzer.TrackTempoAnalysis analysis =
                SmartTempoAnalyzer.analyzePcm16(samples, sampleRate, 8_000L);
        assertTrue("Expected reliable PCM tempo estimate, got " + analysis, analysis.isReliable());
        assertEquals(120.0, analysis.bpm, 4.0);
    }
}
