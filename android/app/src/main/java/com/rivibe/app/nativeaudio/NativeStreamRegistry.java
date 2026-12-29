package com.rivibe.app.nativeaudio;

import android.content.Context;
import android.net.Uri;
import androidx.annotation.OptIn;
import androidx.media3.common.C;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.database.StandaloneDatabaseProvider;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.cache.CacheDataSource;
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor;
import androidx.media3.datasource.cache.SimpleCache;
import androidx.media3.datasource.okhttp.OkHttpDataSource;
import java.io.File;
import java.util.Collections;
import java.util.HashSet;
import java.util.Set;
import java.util.concurrent.TimeUnit;
import okhttp3.Interceptor;
import okhttp3.OkHttpClient;
import okhttp3.Request;

/**
 * Process-wide singleton providing shared OkHttp clients, InnertubeMusicClient,
 * audio configuration, and transport callbacks for the ExoPlayer background service.
 */
public final class NativeStreamRegistry {

    public interface MediaTransportActionListener {
        void onNextRequested();
        void onPreviousRequested();
    }

    public interface AudioConfigChangeListener {
        void onAudioConfigChanged(AudioQualityConfig.AudioEngineConfig config);
    }

    private static final long PRELOAD_CACHE_MAX_BYTES = 128L * 1024L * 1024L;
    private static final long PRELOAD_HEAD_BYTES = 384L * 1024L;
    private static final long PRELOAD_MIN_READY_BYTES = 256L * 1024L;

    private static volatile NativeStreamRegistry instance;

    private final OkHttpClient apiHttpClient;
    private final OkHttpClient mediaHttpClient;
    private final InnertubeMusicClient innertubeClient;
    private volatile MediaTransportActionListener transportListener;
    private volatile AudioConfigChangeListener audioConfigListener;
    private volatile AudioQualityConfig.AudioEngineConfig audioConfig =
            AudioQualityConfig.AudioEngineConfig.defaults();
    private volatile int activeAudioSessionId = 0;
    private volatile OfflineAudioCacheManager offlineCacheManager;
    private volatile SimpleCache streamPreloadCache;
    private final Set<String> activePreloads = Collections.synchronizedSet(new HashSet<>());

    private NativeStreamRegistry() {
        this.apiHttpClient = new OkHttpClient.Builder()
                .connectTimeout(12, TimeUnit.SECONDS)
                .readTimeout(20, TimeUnit.SECONDS)
                .writeTimeout(15, TimeUnit.SECONDS)
                .retryOnConnectionFailure(true)
                .build();

        Interceptor youtubeHeaderInterceptor = chain -> {
            Request request = chain.request();
            String host = request.url().host();
            boolean isYtMedia = host.endsWith("googlevideo.com")
                    || host.endsWith("googleusercontent.com")
                    || host.endsWith("youtube.com")
                    || host.endsWith("youtube-nocookie.com")
                    || host.endsWith("ytimg.com");

            if (!isYtMedia) {
                return chain.proceed(request);
            }

            String clientParam = request.url().queryParameter("c");
            String ua = YouTubeClientConfig.resolveUserAgent(clientParam);
            String origin = YouTubeClientConfig.resolveOrigin(clientParam);
            String referer = YouTubeClientConfig.resolveReferer(clientParam);

            Request.Builder builder = request.newBuilder().header("User-Agent", ua);
            if (origin != null) builder.header("Origin", origin);
            if (referer != null) builder.header("Referer", referer);
            return chain.proceed(builder.build());
        };

        this.mediaHttpClient = new OkHttpClient.Builder()
                .connectTimeout(12, TimeUnit.SECONDS)
                .readTimeout(30, TimeUnit.SECONDS)
                .followRedirects(true)
                .followSslRedirects(true)
                .addInterceptor(youtubeHeaderInterceptor)
                .build();

        NewPipeBridge.ensureInitialized(this.apiHttpClient);
        this.innertubeClient = new InnertubeMusicClient(this.apiHttpClient, this.mediaHttpClient);
    }

    public static NativeStreamRegistry getInstance() {
        if (instance == null) {
            synchronized (NativeStreamRegistry.class) {
                if (instance == null) {
                    instance = new NativeStreamRegistry();
                }
            }
        }
        return instance;
    }

    public OkHttpClient getMediaHttpClient() {
        return mediaHttpClient;
    }

    public InnertubeMusicClient getInnertubeClient() {
        return innertubeClient;
    }

    public OfflineAudioCacheManager getOfflineCacheManager(Context context) {
        if (offlineCacheManager == null) {
            synchronized (this) {
                if (offlineCacheManager == null) {
                    offlineCacheManager = new OfflineAudioCacheManager(context.getApplicationContext());
                }
            }
        }
        return offlineCacheManager;
    }

    @OptIn(markerClass = UnstableApi.class)
    public SimpleCache getStreamPreloadCache(Context context) {
        if (streamPreloadCache == null) {
            synchronized (this) {
                if (streamPreloadCache == null) {
                    Context app = context.getApplicationContext();
                    File dir = new File(app.getCacheDir(), "stream_preload_cache");
                    if (!dir.exists()) {
                        //noinspection ResultOfMethodCallIgnored
                        dir.mkdirs();
                    }
                    streamPreloadCache = new SimpleCache(
                            dir,
                            new LeastRecentlyUsedCacheEvictor(PRELOAD_CACHE_MAX_BYTES),
                            new StandaloneDatabaseProvider(app)
                    );
                }
            }
        }
        return streamPreloadCache;
    }

    @OptIn(markerClass = UnstableApi.class)
    public DataSource.Factory buildCachedHttpDataSourceFactory(
            Context context,
            DataSource.Factory upstreamFactory
    ) {
        return new CacheDataSource.Factory()
                .setCache(getStreamPreloadCache(context))
                .setUpstreamDataSourceFactory(upstreamFactory)
                .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR);
    }

    /**
     * Mochy-style first-seconds preloader: resolves the stream URL and caches the opening
     * audio bytes into Media3 SimpleCache so skipping starts playback from disk immediately.
     */
    @OptIn(markerClass = UnstableApi.class)
    public void prewarmStreamHead(Context context, String rawVideoId, String quality) {
        if (context == null || rawVideoId == null) return;
        String cleanVid = rawVideoId.replace("yt-", "").trim();
        if (cleanVid.isEmpty()) return;

        if (getOfflineCacheManager(context).isCached(null, cleanVid)) {
            return;
        }

        String cacheKey = innertubeClient.buildStreamCacheKey(cleanVid, quality);
        SimpleCache cache = getStreamPreloadCache(context);
        if (cache.getCachedBytes(cacheKey, 0L, PRELOAD_HEAD_BYTES) >= PRELOAD_MIN_READY_BYTES) {
            return;
        }
        if (!activePreloads.add(cacheKey)) {
            return;
        }

        DataSource cacheDataSource = null;
        try {
            InnertubeMusicClient.ResolvedStream resolved =
                    innertubeClient.resolveAudioStream(cleanVid, quality);
            if (resolved == null
                    || resolved.streamUrl == null
                    || !resolved.streamUrl.startsWith("http")
                    || "application/x-mpegURL".equalsIgnoreCase(resolved.mimeType)
                    || resolved.streamUrl.contains(".m3u8")) {
                return;
            }
            if (cache.getCachedBytes(cacheKey, 0L, PRELOAD_HEAD_BYTES) >= PRELOAD_MIN_READY_BYTES) {
                return;
            }

            DataSource.Factory httpFactory = new OkHttpDataSource.Factory(mediaHttpClient);
            cacheDataSource = buildCachedHttpDataSourceFactory(context, httpFactory).createDataSource();
            // Open without a capped length so SimpleCache stores full Content-Length metadata.
            DataSpec spec = new DataSpec.Builder()
                    .setUri(Uri.parse(resolved.streamUrl))
                    .setKey(cacheKey)
                    .build();
            cacheDataSource.open(spec);

            byte[] buffer = new byte[32 * 1024];
            long totalRead = 0L;
            while (totalRead < PRELOAD_HEAD_BYTES && !Thread.currentThread().isInterrupted()) {
                int read = cacheDataSource.read(buffer, 0, buffer.length);
                if (read == C.RESULT_END_OF_INPUT) {
                    break;
                }
                if (read > 0) {
                    totalRead += read;
                }
            }
        } catch (Exception ignored) {
            // Best-effort preload; ExoPlayer will resolve normally if skipped before completion.
        } finally {
            if (cacheDataSource != null) {
                try {
                    cacheDataSource.close();
                } catch (Exception ignored) {}
            }
            activePreloads.remove(cacheKey);
        }
    }

    @OptIn(markerClass = UnstableApi.class)
    public void removePreloadedStream(Context context, String rawVideoId) {
        if (context == null || rawVideoId == null) return;
        String cleanVid = rawVideoId.replace("yt-", "").trim();
        if (cleanVid.isEmpty()) return;
        try {
            SimpleCache cache = getStreamPreloadCache(context);
            String prefix = cleanVid + ":";
            for (String key : new HashSet<>(cache.getKeys())) {
                if (key.startsWith(prefix)) {
                    cache.removeResource(key);
                }
            }
        } catch (Exception ignored) {}
    }

    public void setMediaTransportListener(MediaTransportActionListener listener) {
        this.transportListener = listener;
    }

    public boolean dispatchNextRequested() {
        MediaTransportActionListener listener = this.transportListener;
        if (listener != null) {
            listener.onNextRequested();
            return true;
        }
        return false;
    }

    public boolean dispatchPreviousRequested() {
        MediaTransportActionListener listener = this.transportListener;
        if (listener != null) {
            listener.onPreviousRequested();
            return true;
        }
        return false;
    }

    public AudioQualityConfig.AudioEngineConfig getAudioConfig() {
        return audioConfig;
    }

    public void setAudioConfigChangeListener(AudioConfigChangeListener listener) {
        this.audioConfigListener = listener;
    }

    public void updateAudioConfig(AudioQualityConfig.AudioEngineConfig next) {
        if (next == null) return;
        AudioQualityConfig.AudioEngineConfig prev = this.audioConfig;
        this.audioConfig = next;

        innertubeClient.setContentCountry(next.contentCountry);
        if (!prev.audioQuality.equals(next.audioQuality)
                || !prev.contentCountry.equals(next.contentCountry)) {
            innertubeClient.clearStreamCache();
        }

        AudioConfigChangeListener listener = this.audioConfigListener;
        if (listener != null) {
            listener.onAudioConfigChanged(next);
        }
    }

    public void clearStreamCache() {
        innertubeClient.clearStreamCache();
    }

    public int getActiveAudioSessionId() {
        return activeAudioSessionId;
    }

    public void setActiveAudioSessionId(int sessionId) {
        this.activeAudioSessionId = sessionId;
    }
}
