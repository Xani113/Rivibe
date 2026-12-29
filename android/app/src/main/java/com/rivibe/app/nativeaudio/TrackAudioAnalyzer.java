package com.rivibe.app.nativeaudio;

import android.content.Context;
import android.media.AudioFormat;
import android.media.MediaCodec;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.media3.common.MediaItem;
import java.io.File;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Collections;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Lightweight background audio analyzer using Android MediaExtractor + MediaCodec.
 * Decodes only the intro (~14s) and outro (~14s) segments to mono ~25ms RMS frames
 * and delegates tempo/silence extraction to {@link SmartTempoAnalyzer}.
 * Zero native C++ dependencies; gracefully falls back to UNKNOWN on any error or timeout.
 */
public final class TrackAudioAnalyzer {

    public interface Callback {
        void onAnalyzed(@NonNull String mediaId, @NonNull SmartTempoAnalyzer.TrackTempoAnalysis analysis);
    }

    private static final int MAX_CACHE_ENTRIES = 48;
    private static final long SEGMENT_WINDOW_US = 14_000_000L; // 14s
    private static final long MIN_DUAL_SEGMENT_DURATION_US = 28_000_000L; // 28s
    private static final long SEGMENT_WALL_BUDGET_MS = 4_500L;
    private static final int MAX_FRAMES_PER_SEGMENT = 700;
    private static final int DECODE_TIMEOUT_US = 8_000;

    private final Context appContext;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final ExecutorService executor = Executors.newSingleThreadExecutor(r -> {
        Thread t = new Thread(r, "rivibe-tempo-analyzer");
        t.setDaemon(true);
        t.setPriority(Thread.MIN_PRIORITY);
        return t;
    });

    private final Map<String, SmartTempoAnalyzer.TrackTempoAnalysis> cache =
            Collections.synchronizedMap(new LinkedHashMap<>(MAX_CACHE_ENTRIES + 4, 0.75f, true) {
                @Override
                protected boolean removeEldestEntry(Map.Entry<String, SmartTempoAnalyzer.TrackTempoAnalysis> eldest) {
                    return size() > MAX_CACHE_ENTRIES;
                }
            });

    private final Set<String> inFlight = ConcurrentHashMap.newKeySet();
    private volatile boolean released = false;

    public TrackAudioAnalyzer(@NonNull Context context) {
        this.appContext = context.getApplicationContext();
    }

    @Nullable
    public SmartTempoAnalyzer.TrackTempoAnalysis getCached(@Nullable MediaItem item) {
        if (item == null || item.mediaId.isEmpty()) return null;
        return cache.get(item.mediaId);
    }

    public void analyzeAsync(
            @Nullable MediaItem item,
            @NonNull String audioQuality,
            @Nullable Callback callback
    ) {
        if (released || item == null || item.mediaId.isEmpty()) return;
        String mediaId = item.mediaId;
        SmartTempoAnalyzer.TrackTempoAnalysis cached = cache.get(mediaId);
        if (cached != null) {
            if (callback != null) {
                mainHandler.post(() -> callback.onAnalyzed(mediaId, cached));
            }
            return;
        }
        if (!inFlight.add(mediaId)) {
            return;
        }

        Uri localUri = item.localConfiguration != null ? item.localConfiguration.uri : null;
        String customCacheKey = item.localConfiguration != null ? item.localConfiguration.customCacheKey : null;

        executor.execute(() -> {
            SmartTempoAnalyzer.TrackTempoAnalysis result = SmartTempoAnalyzer.TrackTempoAnalysis.UNKNOWN;
            boolean storeResult = false;
            try {
                if (!released && localUri != null) {
                    SourceTarget target = resolveTarget(localUri, customCacheKey, audioQuality);
                    if (target != null) {
                        SmartTempoAnalyzer.TrackTempoAnalysis decoded = decodeAndAnalyze(target);
                        if (decoded != null) {
                            result = decoded;
                            storeResult = true;
                        }
                    }
                }
            } catch (Throwable ignored) {
                // Any codec/network/seek failure falls back silently to regular crossfade.
            } finally {
                inFlight.remove(mediaId);
            }

            if (storeResult && !released) {
                cache.put(mediaId, result);
            }
            if (callback != null && !released) {
                final SmartTempoAnalyzer.TrackTempoAnalysis finalResult = result;
                mainHandler.post(() -> {
                    if (!released) {
                        callback.onAnalyzed(mediaId, finalResult);
                    }
                });
            }
        });
    }

    public void shutdown() {
        released = true;
        executor.shutdownNow();
        inFlight.clear();
        cache.clear();
    }

    private static final class SourceTarget {
        @Nullable final Uri uri;
        @Nullable final File file;
        @Nullable final String remoteUrl;
        @Nullable final Map<String, String> headers;

        SourceTarget(@Nullable Uri uri, @Nullable File file, @Nullable String remoteUrl, @Nullable Map<String, String> headers) {
            this.uri = uri;
            this.file = file;
            this.remoteUrl = remoteUrl;
            this.headers = headers;
        }
    }

    @Nullable
    private SourceTarget resolveTarget(
            @NonNull Uri uri,
            @Nullable String customCacheKey,
            @NonNull String audioQuality
    ) {
        String scheme = uri.getScheme();
        if (scheme == null) return null;

        if ("rivibe".equalsIgnoreCase(scheme)) {
            String videoId = uri.getLastPathSegment();
            if (videoId == null || videoId.isEmpty()) return null;
            NativeStreamRegistry registry = NativeStreamRegistry.getInstance();
            File cachedFile = registry.getOfflineCacheManager(appContext)
                    .findCachedFileForKey(customCacheKey, videoId);
            if (cachedFile != null && cachedFile.exists() && cachedFile.length() > 0) {
                return new SourceTarget(null, cachedFile, null, null);
            }
            // Reuse already-resolved stream URL from Innertube cache; never trigger extra API calls.
            InnertubeMusicClient.ResolvedStream resolved =
                    registry.getInnertubeClient().getCachedStream(videoId, audioQuality);
            if (resolved == null || resolved.streamUrl == null || resolved.streamUrl.isEmpty()) {
                return null;
            }
            return new SourceTarget(null, null, resolved.streamUrl, buildYouTubeHeaders(resolved.streamUrl));
        }

        if ("file".equalsIgnoreCase(scheme)) {
            String path = uri.getPath();
            if (path == null || path.isEmpty()) return null;
            File file = new File(path);
            if (file.exists() && file.length() > 0) {
                return new SourceTarget(null, file, null, null);
            }
            return null;
        }

        if ("content".equalsIgnoreCase(scheme)) {
            return new SourceTarget(uri, null, null, null);
        }

        if ("http".equalsIgnoreCase(scheme) || "https".equalsIgnoreCase(scheme)) {
            String url = uri.toString();
            return new SourceTarget(null, null, url, buildYouTubeHeaders(url));
        }

        return null;
    }

    @Nullable
    private static Map<String, String> buildYouTubeHeaders(@NonNull String url) {
        Uri parsed = Uri.parse(url);
        String host = parsed.getHost();
        if (host == null) return null;
        boolean isYtMedia = host.endsWith("googlevideo.com")
                || host.endsWith("googleusercontent.com")
                || host.endsWith("youtube.com")
                || host.endsWith("youtube-nocookie.com");
        if (!isYtMedia) return null;

        String clientParam = parsed.getQueryParameter("c");
        Map<String, String> headers = new HashMap<>();
        headers.put("User-Agent", YouTubeClientConfig.resolveUserAgent(clientParam));
        String origin = YouTubeClientConfig.resolveOrigin(clientParam);
        if (origin != null) headers.put("Origin", origin);
        String referer = YouTubeClientConfig.resolveReferer(clientParam);
        if (referer != null) headers.put("Referer", referer);
        return headers;
    }

    @Nullable
    private SmartTempoAnalyzer.TrackTempoAnalysis decodeAndAnalyze(@NonNull SourceTarget target) {
        MediaExtractor extractor = new MediaExtractor();
        MediaCodec codec = null;
        try {
            if (target.file != null) {
                extractor.setDataSource(target.file.getAbsolutePath());
            } else if (target.uri != null) {
                extractor.setDataSource(appContext, target.uri, null);
            } else if (target.remoteUrl != null) {
                extractor.setDataSource(target.remoteUrl, target.headers);
            } else {
                return null;
            }

            int audioTrackIdx = findAudioTrackIndex(extractor);
            if (audioTrackIdx < 0) return null;

            extractor.selectTrack(audioTrackIdx);
            MediaFormat format = extractor.getTrackFormat(audioTrackIdx);
            String mime = format.getString(MediaFormat.KEY_MIME);
            if (mime == null || !mime.startsWith("audio/")) return null;

            long durationUs = format.containsKey(MediaFormat.KEY_DURATION)
                    ? format.getLong(MediaFormat.KEY_DURATION)
                    : 0L;
            long totalDurationMs = durationUs > 0L ? durationUs / 1000L : 0L;

            codec = MediaCodec.createDecoderByType(mime);
            codec.configure(format, null, null, 0);
            codec.start();

            SegmentDecode intro = decodeWindow(extractor, codec, format, 0L, SEGMENT_WINDOW_US);
            if (intro == null || intro.rmsFrames.length < 10) {
                return null;
            }

            double[] outroFrames = intro.rmsFrames;
            if (durationUs >= MIN_DUAL_SEGMENT_DURATION_US && !released) {
                long outroStartUs = Math.max(0L, durationUs - SEGMENT_WINDOW_US);
                SegmentDecode outro = decodeWindow(extractor, codec, format, outroStartUs, durationUs);
                if (outro != null && outro.rmsFrames.length >= 10) {
                    outroFrames = outro.rmsFrames;
                }
            }

            return SmartTempoAnalyzer.analyzeSegments(
                    intro.rmsFrames,
                    outroFrames,
                    intro.frameDurationMs,
                    totalDurationMs
            );
        } catch (Throwable ignored) {
            return null;
        } finally {
            if (codec != null) {
                try {
                    codec.stop();
                } catch (Throwable ignored) {}
                try {
                    codec.release();
                } catch (Throwable ignored) {}
            }
            try {
                extractor.release();
            } catch (Throwable ignored) {}
        }
    }

    private static int findAudioTrackIndex(@NonNull MediaExtractor extractor) {
        int count = extractor.getTrackCount();
        for (int i = 0; i < count; i++) {
            MediaFormat fmt = extractor.getTrackFormat(i);
            String mime = fmt.getString(MediaFormat.KEY_MIME);
            if (mime != null && mime.startsWith("audio/")) {
                return i;
            }
        }
        return -1;
    }

    private static final class SegmentDecode {
        final double[] rmsFrames;
        final double frameDurationMs;

        SegmentDecode(double[] rmsFrames, double frameDurationMs) {
            this.rmsFrames = rmsFrames;
            this.frameDurationMs = frameDurationMs;
        }
    }

    @Nullable
    private SegmentDecode decodeWindow(
            @NonNull MediaExtractor extractor,
            @NonNull MediaCodec codec,
            @NonNull MediaFormat initialFormat,
            long startUs,
            long endUs
    ) {
        if (startUs > 0L) {
            codec.flush();
            extractor.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC);
        }

        int sampleRate = initialFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE)
                ? initialFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                : 44100;
        int channels = initialFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT)
                ? Math.max(1, initialFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
                : 2;
        int pcmEncoding = AudioFormat.ENCODING_PCM_16BIT;
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.N
                && initialFormat.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
            pcmEncoding = initialFormat.getInteger(MediaFormat.KEY_PCM_ENCODING);
        }

        int frameSize = Math.max(1, (int) Math.round(sampleRate * (SmartTempoAnalyzer.DEFAULT_FRAME_MS / 1000.0)));
        double[] frames = new double[MAX_FRAMES_PER_SEGMENT];
        int frameCount = 0;
        double accumSumSq = 0.0;
        int accumSamples = 0;

        MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
        boolean inputDone = false;
        boolean outputDone = false;
        long deadlineMs = SystemClock.elapsedRealtime() + SEGMENT_WALL_BUDGET_MS;

        while (!outputDone && !released && frameCount < MAX_FRAMES_PER_SEGMENT) {
            if (SystemClock.elapsedRealtime() >= deadlineMs) {
                break;
            }

            if (!inputDone) {
                int inIdx = codec.dequeueInputBuffer(DECODE_TIMEOUT_US);
                if (inIdx >= 0) {
                    ByteBuffer inBuf = codec.getInputBuffer(inIdx);
                    if (inBuf == null) {
                        inputDone = true;
                        codec.queueInputBuffer(inIdx, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
                    } else {
                        int sampleSize = extractor.readSampleData(inBuf, 0);
                        long sampleTimeUs = extractor.getSampleTime();
                        if (sampleSize < 0 || (endUs > 0L && sampleTimeUs > endUs + 500_000L)) {
                            codec.queueInputBuffer(inIdx, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
                            inputDone = true;
                        } else {
                            codec.queueInputBuffer(inIdx, 0, sampleSize, Math.max(0L, sampleTimeUs), 0);
                            extractor.advance();
                        }
                    }
                }
            }

            int outIdx = codec.dequeueOutputBuffer(info, DECODE_TIMEOUT_US);
            if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                MediaFormat outFmt = codec.getOutputFormat();
                if (outFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                    sampleRate = Math.max(8000, outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE));
                    frameSize = Math.max(1, (int) Math.round(sampleRate * (SmartTempoAnalyzer.DEFAULT_FRAME_MS / 1000.0)));
                }
                if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                    channels = Math.max(1, outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT));
                }
                if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.N
                        && outFmt.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                    pcmEncoding = outFmt.getInteger(MediaFormat.KEY_PCM_ENCODING);
                }
            } else if (outIdx >= 0) {
                if ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                    outputDone = true;
                }
                ByteBuffer outBuf = codec.getOutputBuffer(outIdx);
                boolean inWindow = startUs <= 0L || info.presentationTimeUs + 100_000L >= startUs;
                if (outBuf != null && info.size > 0 && inWindow) {
                    outBuf.position(info.offset);
                    outBuf.limit(info.offset + info.size);
                    outBuf.order(ByteOrder.LITTLE_ENDIAN);

                    int bytesPerSample = (pcmEncoding == AudioFormat.ENCODING_PCM_FLOAT) ? 4
                            : (pcmEncoding == AudioFormat.ENCODING_PCM_8BIT) ? 1 : 2;
                    int stride = bytesPerSample * channels;
                    int available = info.size / Math.max(1, stride);

                    for (int s = 0; s < available && frameCount < MAX_FRAMES_PER_SEGMENT; s++) {
                        double mono = 0.0;
                        for (int ch = 0; ch < channels; ch++) {
                            if (pcmEncoding == AudioFormat.ENCODING_PCM_FLOAT) {
                                mono += outBuf.getFloat();
                            } else if (pcmEncoding == AudioFormat.ENCODING_PCM_8BIT) {
                                mono += ((outBuf.get() & 0xFF) - 128) / 128.0;
                            } else {
                                mono += outBuf.getShort() / 32768.0;
                            }
                        }
                        mono /= channels;
                        accumSumSq += mono * mono;
                        accumSamples++;
                        if (accumSamples >= frameSize) {
                            frames[frameCount++] = Math.sqrt(accumSumSq / accumSamples);
                            accumSumSq = 0.0;
                            accumSamples = 0;
                        }
                    }
                }
                codec.releaseOutputBuffer(outIdx, false);
                if (endUs > 0L && info.presentationTimeUs >= endUs) {
                    break;
                }
            }
        }

        if (frameCount <= 0) {
            return null;
        }
        double[] trimmed = new double[frameCount];
        System.arraycopy(frames, 0, trimmed, 0, frameCount);
        double frameDurationMs = (frameSize * 1000.0) / Math.max(8000, sampleRate);
        return new SegmentDecode(trimmed, frameDurationMs);
    }
}
