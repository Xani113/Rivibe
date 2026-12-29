package com.rivibe.app.nativeaudio;

import java.util.Arrays;

/**
 * Pure-Java tempo (BPM), onset confidence, leading/trailing silence, and energy analyzer.
 * Operates on short-time RMS energy envelopes (~25 ms frames) with zero Android dependencies
 * so it can be unit-tested directly on the JVM and keeps APK size unchanged (no native NDK).
 */
public final class SmartTempoAnalyzer {

    public static final double MIN_RELIABLE_CONFIDENCE = 0.30;
    public static final double MIN_VALID_BPM = 60.0;
    public static final double MAX_VALID_BPM = 200.0;
    public static final double MIN_SEARCH_BPM = 70.0;
    public static final double MAX_SEARCH_BPM = 180.0;
    public static final long MAX_LEADING_SILENCE_MS = 15_000L;
    public static final long MIN_TRAILING_SILENCE_MS = 250L;
    public static final double MIN_SILENCE_THRESHOLD = 0.012;
    public static final double SILENCE_PEAK_RATIO = 0.10;
    public static final double DEFAULT_FRAME_MS = 25.0;

    private SmartTempoAnalyzer() {}

    public static final class TrackTempoAnalysis {
        public static final TrackTempoAnalysis UNKNOWN =
                new TrackTempoAnalysis(0.0, 0.0, 0L, 0L, 0.5);

        public final double bpm;
        public final double confidence;
        public final long leadingSilenceEndMs;
        public final long trailingSilenceStartMs;
        public final double energyNorm;

        public TrackTempoAnalysis(
                double bpm,
                double confidence,
                long leadingSilenceEndMs,
                long trailingSilenceStartMs,
                double energyNorm
        ) {
            this.bpm = Double.isFinite(bpm) ? Math.max(0.0, bpm) : 0.0;
            this.confidence = Double.isFinite(confidence)
                    ? Math.max(0.0, Math.min(1.0, confidence))
                    : 0.0;
            this.leadingSilenceEndMs = Math.max(0L, leadingSilenceEndMs);
            this.trailingSilenceStartMs = Math.max(0L, trailingSilenceStartMs);
            this.energyNorm = Double.isFinite(energyNorm)
                    ? Math.max(0.0, Math.min(1.0, energyNorm))
                    : 0.5;
        }

        public boolean isReliable() {
            return bpm >= MIN_VALID_BPM
                    && bpm <= MAX_VALID_BPM
                    && confidence >= MIN_RELIABLE_CONFIDENCE;
        }

        @Override
        public String toString() {
            return "TrackTempoAnalysis{bpm=" + bpm
                    + ", conf=" + confidence
                    + ", leadTrim=" + leadingSilenceEndMs
                    + "ms, trailStart=" + trailingSilenceStartMs
                    + "ms, energy=" + energyNorm + "}";
        }
    }

    public static final class BpmEstimate {
        public final double bpm;
        public final double confidence;

        public BpmEstimate(double bpm, double confidence) {
            this.bpm = bpm;
            this.confidence = confidence;
        }
    }

    /**
     * Convenience entry point for full mono 16-bit PCM buffers (used by tests or small clips).
     */
    public static TrackTempoAnalysis analyzePcm16(
            short[] monoSamples,
            int sampleRate,
            long totalDurationMs
    ) {
        if (monoSamples == null || monoSamples.length == 0 || sampleRate <= 0) {
            return TrackTempoAnalysis.UNKNOWN;
        }
        int frameSize = Math.max(1, (int) Math.round(sampleRate * (DEFAULT_FRAME_MS / 1000.0)));
        double frameDurationMs = (frameSize * 1000.0) / sampleRate;
        double[] rms = computeRmsFrames(monoSamples, monoSamples.length, frameSize);
        long resolvedDurationMs = totalDurationMs > 0L
                ? totalDurationMs
                : Math.round((monoSamples.length * 1000.0) / sampleRate);
        return analyzeSegments(rms, rms, frameDurationMs, resolvedDurationMs);
    }

    /**
     * Computes RMS frames normalized to [0, 1] from mono 16-bit PCM samples.
     */
    public static double[] computeRmsFrames(short[] monoSamples, int length, int frameSize) {
        int safeLen = Math.min(length, monoSamples.length);
        if (safeLen <= 0 || frameSize <= 0) {
            return new double[0];
        }
        int frameCount = safeLen / frameSize;
        if (frameCount <= 0) {
            return new double[0];
        }
        double[] rms = new double[frameCount];
        for (int f = 0; f < frameCount; f++) {
            int start = f * frameSize;
            double sumSq = 0.0;
            for (int i = 0; i < frameSize; i++) {
                double s = monoSamples[start + i] / 32768.0;
                sumSq += s * s;
            }
            rms[f] = Math.sqrt(sumSq / frameSize);
        }
        return rms;
    }

    /**
     * Analyzes intro and outro RMS energy envelopes to produce BPM, confidence,
     * silence bounds, and normalized energy.
     */
    public static TrackTempoAnalysis analyzeSegments(
            double[] introRms,
            double[] outroRms,
            double frameDurationMs,
            long totalDurationMs
    ) {
        double safeFrameMs = (Double.isFinite(frameDurationMs) && frameDurationMs >= 5.0)
                ? frameDurationMs
                : DEFAULT_FRAME_MS;
        double[] intro = introRms != null ? introRms : new double[0];
        double[] outro = outroRms != null ? outroRms : new double[0];
        if (intro.length == 0 && outro.length == 0) {
            return TrackTempoAnalysis.UNKNOWN;
        }

        double refPeak = computePercentile(intro, outro, 0.90);
        double threshold = Math.max(MIN_SILENCE_THRESHOLD, refPeak * SILENCE_PEAK_RATIO);

        long leadingSilenceEndMs = detectLeadingSilenceEndMs(intro, safeFrameMs, threshold);
        long trailingSilenceStartMs = detectTrailingSilenceStartMs(
                outro, safeFrameMs, threshold, totalDurationMs
        );
        double energyNorm = computeEnergyNorm(intro, outro, threshold);

        BpmEstimate introBpm = intro.length >= 40
                ? estimateBpmFromOnsets(intro, safeFrameMs)
                : new BpmEstimate(0.0, 0.0);
        BpmEstimate outroBpm = (outro.length >= 40 && outro != intro)
                ? estimateBpmFromOnsets(outro, safeFrameMs)
                : introBpm;

        BpmEstimate chosen = combineBpmEstimates(introBpm, outroBpm);
        return new TrackTempoAnalysis(
                chosen.bpm,
                chosen.confidence,
                leadingSilenceEndMs,
                trailingSilenceStartMs,
                energyNorm
        );
    }

    private static BpmEstimate combineBpmEstimates(BpmEstimate intro, BpmEstimate outro) {
        boolean introOk = intro.bpm >= MIN_VALID_BPM && intro.bpm <= MAX_VALID_BPM;
        boolean outroOk = outro.bpm >= MIN_VALID_BPM && outro.bpm <= MAX_VALID_BPM;
        if (!introOk && !outroOk) {
            return new BpmEstimate(0.0, 0.0);
        }
        if (introOk && !outroOk) {
            return intro;
        }
        if (!introOk) {
            return outro;
        }
        // If intro and outro agree closely (same tempo or octave), boost confidence slightly.
        double relDiff = Math.abs(intro.bpm - outro.bpm) / Math.max(intro.bpm, outro.bpm);
        if (relDiff <= 0.05) {
            double avgBpm = (intro.bpm * intro.confidence + outro.bpm * outro.confidence)
                    / Math.max(0.0001, intro.confidence + outro.confidence);
            double conf = Math.min(1.0, Math.max(intro.confidence, outro.confidence) * 1.12);
            return new BpmEstimate(avgBpm, conf);
        }
        return intro.confidence >= outro.confidence ? intro : outro;
    }

    /**
     * Estimates tempo in BPM using half-wave rectified log-energy onset flux
     * followed by normalized autocorrelation with a gentle tempo prior around 120 BPM.
     */
    public static BpmEstimate estimateBpmFromOnsets(double[] rmsFrames, double frameDurationMs) {
        if (rmsFrames == null || rmsFrames.length < 40 || !Double.isFinite(frameDurationMs) || frameDurationMs <= 0.0) {
            return new BpmEstimate(0.0, 0.0);
        }

        int n = rmsFrames.length;
        double[] flux = new double[n];
        double prevLog = Math.log1p(Math.max(0.0, rmsFrames[0]) * 12.0);
        double fluxSum = 0.0;
        for (int i = 1; i < n; i++) {
            double curLog = Math.log1p(Math.max(0.0, rmsFrames[i]) * 12.0);
            double diff = curLog - prevLog;
            prevLog = curLog;
            if (diff > 0.0) {
                flux[i] = diff;
                fluxSum += diff;
            }
        }

        double meanFlux = fluxSum / n;
        if (meanFlux <= 1e-6) {
            return new BpmEstimate(0.0, 0.0);
        }

        // Subtract mean and compute total energy for normalized autocorrelation.
        double[] centered = new double[n];
        double energy = 0.0;
        for (int i = 0; i < n; i++) {
            double v = flux[i] - meanFlux;
            centered[i] = v;
            energy += v * v;
        }
        if (energy <= 1e-8) {
            return new BpmEstimate(0.0, 0.0);
        }

        int minLag = Math.max(2, (int) Math.floor((60_000.0 / MAX_SEARCH_BPM) / frameDurationMs));
        int maxLag = Math.min(n / 2, (int) Math.ceil((60_000.0 / MIN_SEARCH_BPM) / frameDurationMs));
        if (maxLag <= minLag + 2) {
            return new BpmEstimate(0.0, 0.0);
        }

        int lagCount = maxLag - minLag + 1;
        double[] rawAc = new double[lagCount];
        double[] weightedAc = new double[lagCount];
        double bestWeighted = Double.NEGATIVE_INFINITY;
        int bestIdx = -1;

        for (int idx = 0; idx < lagCount; idx++) {
            int lag = minLag + idx;
            double sum = 0.0;
            int count = n - lag;
            for (int i = 0; i < count; i++) {
                sum += centered[i] * centered[i + lag];
            }
            // Scale by n / count to prevent bias against longer lags.
            double ac = (sum / energy) * ((double) n / count);
            rawAc[idx] = ac;

            double bpm = 60_000.0 / (lag * frameDurationMs);
            double octavesFrom120 = Math.log(bpm / 120.0) / Math.log(2.0);
            double prior = Math.exp(-0.5 * (octavesFrom120 / 0.55) * (octavesFrom120 / 0.55));
            double weighted = ac * prior;
            weightedAc[idx] = weighted;

            if (weighted > bestWeighted) {
                bestWeighted = weighted;
                bestIdx = idx;
            }
        }

        if (bestIdx < 0 || rawAc[bestIdx] <= 0.0) {
            return new BpmEstimate(0.0, 0.0);
        }

        // Parabolic interpolation on raw autocorrelation around bestIdx for sub-frame precision.
        double refinedLag = minLag + bestIdx;
        if (bestIdx > 0 && bestIdx < lagCount - 1) {
            double y0 = rawAc[bestIdx - 1];
            double y1 = rawAc[bestIdx];
            double y2 = rawAc[bestIdx + 1];
            double denom = 2.0 * (y0 - 2.0 * y1 + y2);
            if (Math.abs(denom) > 1e-9) {
                double delta = (y0 - y2) / denom;
                if (delta >= -0.5 && delta <= 0.5) {
                    refinedLag += delta;
                }
            }
        }

        double bestBpm = 60_000.0 / (refinedLag * frameDurationMs);
        double[] sortedRaw = Arrays.copyOf(rawAc, lagCount);
        Arrays.sort(sortedRaw);
        double medianRaw = Math.max(0.0, sortedRaw[lagCount / 2]);
        double peakRaw = Math.max(0.0, rawAc[bestIdx]);

        // Combine absolute periodicity strength with prominence above median noise floor.
        double prominence = Math.max(0.0, peakRaw - medianRaw);
        double confidence = clampUnit(peakRaw * 0.65 + prominence * 0.90);

        if (bestBpm < MIN_VALID_BPM || bestBpm > MAX_VALID_BPM) {
            return new BpmEstimate(0.0, 0.0);
        }
        return new BpmEstimate(bestBpm, confidence);
    }

    private static long detectLeadingSilenceEndMs(double[] intro, double frameDurationMs, double threshold) {
        if (intro.length < 2) return 0L;
        for (int i = 0; i < intro.length - 1; i++) {
            if (intro[i] >= threshold && intro[i + 1] >= threshold) {
                long ms = Math.round(i * frameDurationMs);
                return Math.min(MAX_LEADING_SILENCE_MS, ms);
            }
        }
        return 0L;
    }

    private static long detectTrailingSilenceStartMs(
            double[] outro,
            double frameDurationMs,
            double threshold,
            long totalDurationMs
    ) {
        if (outro.length < 2 || totalDurationMs <= CrossfadeMath.MIN_TRACK_DURATION_MS) {
            return 0L;
        }
        int lastActiveIdx = -1;
        for (int i = outro.length - 1; i >= 1; i--) {
            if (outro[i] >= threshold && outro[i - 1] >= threshold) {
                lastActiveIdx = i;
                break;
            }
        }
        if (lastActiveIdx < 0) {
            return 0L;
        }
        int trailingFrames = (outro.length - 1) - lastActiveIdx;
        long trailingSilenceMs = Math.round(trailingFrames * frameDurationMs);
        if (trailingSilenceMs < MIN_TRAILING_SILENCE_MS) {
            return 0L;
        }
        long startMs = totalDurationMs - trailingSilenceMs;
        return startMs > CrossfadeMath.MIN_TRACK_DURATION_MS ? startMs : 0L;
    }

    private static double computeEnergyNorm(double[] intro, double[] outro, double threshold) {
        double sum = 0.0;
        int count = 0;
        for (double v : intro) {
            if (Double.isFinite(v) && v >= threshold) {
                sum += v;
                count++;
            }
        }
        if (outro != intro) {
            for (double v : outro) {
                if (Double.isFinite(v) && v >= threshold) {
                    sum += v;
                    count++;
                }
            }
        }
        if (count == 0) return 0.5;
        // Typical mastered music RMS sits around 0.12 - 0.35.
        double mean = sum / count;
        return clampUnit(mean / 0.32);
    }

    private static double computePercentile(double[] a, double[] b, double p) {
        int len = a.length + (b == a ? 0 : b.length);
        if (len == 0) return 0.0;
        double[] all = new double[len];
        int k = 0;
        for (double v : a) {
            all[k++] = Double.isFinite(v) ? Math.max(0.0, v) : 0.0;
        }
        if (b != a) {
            for (double v : b) {
                all[k++] = Double.isFinite(v) ? Math.max(0.0, v) : 0.0;
            }
        }
        Arrays.sort(all);
        int idx = Math.max(0, Math.min(len - 1, (int) Math.floor(p * (len - 1))));
        return all[idx];
    }

    private static double clampUnit(double v) {
        if (!Double.isFinite(v)) return 0.0;
        return Math.max(0.0, Math.min(1.0, v));
    }
}
