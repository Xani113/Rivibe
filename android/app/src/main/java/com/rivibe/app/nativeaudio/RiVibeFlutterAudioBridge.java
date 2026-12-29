package com.rivibe.app.nativeaudio;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ComponentName;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.media.AudioDeviceCallback;
import android.media.AudioDeviceInfo;
import android.media.AudioManager;
import android.media.audiofx.AudioEffect;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.core.app.ActivityCompat;
import androidx.core.content.ContextCompat;
import androidx.core.content.FileProvider;
import androidx.media3.common.C;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MediaMetadata;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.Player;
import androidx.media3.session.MediaController;
import androidx.media3.session.SessionToken;
import com.google.common.util.concurrent.ListenableFuture;
import com.rivibe.app.AppUpdateHelper;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.EventChannel;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicLong;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Flutter MethodChannel + EventChannel bridge exposing RiVibe's native Innertube client
 * and Media3 ExoPlayer background playback service to Dart.
 */
public final class RiVibeFlutterAudioBridge
        implements MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private static final String METHOD_CHANNEL = "com.rivibe.app/native_music";
    private static final String EVENT_CHANNEL = "com.rivibe.app/native_music_events";
    private static final long PROGRESS_INTERVAL_MS = 350L;
    private static final int REQ_CODE_EXPORT_BACKUP = 9401;
    private static final int REQ_CODE_IMPORT_BACKUP = 9402;
    private static final int REQ_CODE_EQUALIZER = 9403;
    private static final int REQ_CODE_AUDIO_PERMISSION = 9404;
    private static final int BACKUP_OP_NONE = 0;
    private static final int BACKUP_OP_EXPORT = 1;
    private static final int BACKUP_OP_IMPORT = 2;
    private static final int MAX_BACKUP_BYTES = 16 * 1024 * 1024;

    private final Activity activity;
    private final Context appContext;
    private final ExecutorService networkExecutor = Executors.newCachedThreadPool();
    private final ExecutorService prewarmExecutor = Executors.newFixedThreadPool(2, r -> {
        Thread t = new Thread(r, "rivibe-stream-prewarm");
        t.setDaemon(true);
        return t;
    });
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final MethodChannel methodChannel;
    private final EventChannel eventChannel;

    @Nullable
    private volatile EventChannel.EventSink eventSink;

    private ListenableFuture<MediaController> controllerFuture;
    private MediaController mediaController;

    @Nullable
    private MethodChannel.Result pendingBackupResult;
    @Nullable
    private MethodChannel.Result pendingAudioPermissionResult;
    @Nullable
    private String pendingBackupJson;
    private int pendingBackupOp = BACKUP_OP_NONE;

    private final AtomicLong playCommandGen = new AtomicLong(0L);
    private volatile String activeTrackId = "";
    private volatile String activeVideoId = "";
    private volatile boolean currentIsLiveStream = false;
    private volatile float currentVolume = 0.85f;
    private volatile boolean currentMuted = false;
    private volatile long switchGraceUntilMs = 0L;
    private volatile long pendingSeekTargetMs = -1L;
    private volatile long pendingSeekUntilMs = 0L;
    private volatile String pendingSeekTrackId = "";
    private volatile boolean disposed = false;
    private volatile String lastEmittedAudioRoute = "";

    // Velune-style single-source Media3 queue state
    @Nullable
    private volatile InnertubeJsonParser.WatchEndpointSpec queueEndpoint = null;
    @Nullable
    private volatile String queueContinuation = null;
    private volatile String queueSeedPlaylistId = "";
    private volatile boolean infiniteRadioEnabled = true;
    private volatile boolean hideExplicitEnabled = false;
    private volatile boolean shuffleEnabled = false;
    private volatile boolean nextPageInFlight = false;
    private final Set<String> autoplayTrackIds = ConcurrentHashMap.newKeySet();
    private final Map<String, Map<String, Object>> knownTrackMaps = new ConcurrentHashMap<>();

    @Nullable
    private final AudioManager audioManager;
    @Nullable
    private final AudioDeviceCallback audioDeviceCallback;

    private final Runnable progressTicker = new Runnable() {
        @Override
        public void run() {
            MediaController controller = mediaController;
            if (controller != null && controller.isConnected()) {
                emitPlaybackState(controller);
                boolean inSwitchGrace = System.currentTimeMillis() < switchGraceUntilMs
                        && controller.getPlayWhenReady()
                        && controller.getPlaybackState() != Player.STATE_ENDED;
                if (controller.isPlaying()
                        || controller.getPlaybackState() == Player.STATE_BUFFERING
                        || inSwitchGrace) {
                    mainHandler.postDelayed(this, PROGRESS_INTERVAL_MS);
                    return;
                }
            }
        }
    };

    private final Player.Listener playerListener = new Player.Listener() {
        @Override
        public void onIsPlayingChanged(boolean isPlaying) {
            if (mediaController != null) {
                emitPlaybackState(mediaController);
            }
            if (isPlaying) {
                startProgressTicker();
            }
        }

        @Override
        public void onMediaItemTransition(MediaItem mediaItem, int reason) {
            MediaController controller = mediaController;
            if (mediaItem == null || controller == null) return;
            String prevTrackId = activeTrackId;
            activeTrackId = mediaItem.mediaId;
            activeVideoId = extractVideoIdFromMediaItem(mediaItem);
            currentIsLiveStream = false;
            switchGraceUntilMs = System.currentTimeMillis() + 5500L;
            prewarmUpcomingControllerItem(controller);
            startProgressTicker();
            emitQueueSnapshot(
                    controller,
                    prevTrackId,
                    reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO
            );
            maybeTriggerQueueContinuation(controller, false);
        }

        @Override
        public void onPlaybackStateChanged(int playbackState) {
            MediaController controller = mediaController;
            if (controller == null) return;
            emitPlaybackState(controller);
            if (playbackState == Player.STATE_BUFFERING || controller.isPlaying()) {
                startProgressTicker();
            } else if (playbackState == Player.STATE_ENDED) {
                if (infiniteRadioEnabled
                        && controller.getRepeatMode() == Player.REPEAT_MODE_OFF
                        && canExtendNativeQueue(controller)) {
                    maybeTriggerQueueContinuation(controller, true);
                    return;
                }
                Map<String, Object> ended = new HashMap<>();
                ended.put("type", "playbackEnded");
                ended.put("trackId", activeTrackId);
                sendEvent(ended);
            }
        }

        @Override
        public void onRepeatModeChanged(int repeatMode) {
            MediaController controller = mediaController;
            if (controller != null) {
                emitQueueSnapshot(controller, activeTrackId, false);
            }
        }

        @Override
        public void onPlayerError(@NonNull PlaybackException error) {
            String vid = activeVideoId;
            if (vid != null && !vid.isEmpty()) {
                NativeStreamRegistry registry = NativeStreamRegistry.getInstance();
                registry.getInnertubeClient().invalidateStream(vid);
                if (!disposed && !prewarmExecutor.isShutdown()) {
                    try {
                        prewarmExecutor.execute(() -> registry.removePreloadedStream(appContext, vid));
                    } catch (java.util.concurrent.RejectedExecutionException ignored) {}
                }
            }
            Map<String, Object> payload = new HashMap<>();
            payload.put("type", "playbackError");
            payload.put("trackId", activeTrackId);
            payload.put("message", extractReadableError(error));
            payload.put("code", String.valueOf(error.errorCode));
            sendEvent(payload);
        }
    };

    public RiVibeFlutterAudioBridge(@NonNull Activity activity, @NonNull FlutterEngine engine) {
        this.activity = activity;
        this.appContext = activity.getApplicationContext();

        this.methodChannel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), METHOD_CHANNEL);
        this.methodChannel.setMethodCallHandler(this);

        this.eventChannel = new EventChannel(engine.getDartExecutor().getBinaryMessenger(), EVENT_CHANNEL);
        this.eventChannel.setStreamHandler(this);
        this.audioManager = (AudioManager) appContext.getSystemService(Context.AUDIO_SERVICE);
        if (this.audioManager != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            this.audioDeviceCallback = new AudioDeviceCallback() {
                @Override
                public void onAudioDevicesAdded(AudioDeviceInfo[] addedDevices) {
                    emitAudioRouteIfChanged();
                }

                @Override
                public void onAudioDevicesRemoved(AudioDeviceInfo[] removedDevices) {
                    emitAudioRouteIfChanged();
                }
            };
            this.audioManager.registerAudioDeviceCallback(this.audioDeviceCallback, mainHandler);
        } else {
            this.audioDeviceCallback = null;
        }
        this.lastEmittedAudioRoute = detectCurrentAudioRoute();
        networkExecutor.execute(() -> pruneTempAndWebCaches(appContext, false));
        YouTubeIframeEngine.getInstance(appContext).attachToActivity(activity);

        NativeStreamRegistry.getInstance().setMediaTransportListener(
                new NativeStreamRegistry.MediaTransportActionListener() {
                    @Override
                    public void onNextRequested() {
                        Map<String, Object> event = new HashMap<>();
                        event.put("type", "mediaNext");
                        mainHandler.post(() -> sendEvent(event));
                    }

                    @Override
                    public void onPreviousRequested() {
                        Map<String, Object> event = new HashMap<>();
                        event.put("type", "mediaPrevious");
                        mainHandler.post(() -> sendEvent(event));
                    }
                }
        );
    }

    @Override
    public void onListen(Object arguments, EventChannel.EventSink events) {
        this.eventSink = events;
    }

    @Override
    public void onCancel(Object arguments) {
        this.eventSink = null;
    }

    private void sendEvent(Map<String, Object> event) {
        EventChannel.EventSink sink = this.eventSink;
        if (sink != null) {
            mainHandler.post(() -> {
                EventChannel.EventSink current = this.eventSink;
                if (current != null) {
                    current.success(event);
                }
            });
        }
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        switch (call.method) {
            case "searchCatalog" -> handleSearchCatalog(call, result);
            case "searchPlaylists" -> handleSearchPlaylists(call, result);
            case "getSearchSuggestions" -> handleGetSearchSuggestions(call, result);
            case "fetchArtistProfile" -> handleFetchArtistProfile(call, result);
            case "getRecommendations" -> handleGetRecommendations(call, result);
            case "playTrack" -> handlePlayTrack(call, result);
            case "setUpcomingQueue" -> handleSetUpcomingQueue(call, result);
            case "playQueue" -> handlePlayQueue(call, result);
            case "playQueueIndex" -> handlePlayQueueIndex(call, result);
            case "skipToNext" -> handleSkipToNext(result);
            case "skipToPrevious" -> handleSkipToPrevious(call, result);
            case "addToQueue" -> handleAddToQueue(call, result);
            case "playNext" -> handlePlayNext(call, result);
            case "removeFromQueue" -> handleRemoveFromQueue(call, result);
            case "moveQueueItem" -> handleMoveQueueItem(call, result);
            case "clearUpcomingQueue" -> handleClearUpcomingQueue(result);
            case "reorderUpcomingQueue" -> handleReorderUpcomingQueue(call, result);
            case "setInfiniteRadio" -> handleSetInfiniteRadio(call, result);
            case "setHideExplicit" -> handleSetHideExplicit(call, result);
            case "getQueueSnapshot" -> handleGetQueueSnapshot(result);
            case "setRepeatMode" -> handleSetRepeatMode(call, result);
            case "pause" -> handlePause(result);
            case "resume" -> handleResume(result);
            case "seekTo" -> handleSeekTo(call, result);
            case "setVolume" -> handleSetVolume(call, result);
            case "stop" -> handleStop(result);
            case "getPlaybackState" -> handleGetPlaybackState(result);
            case "minimizeApp" -> handleMinimizeApp(result);
            case "configureAudioEngine" -> handleConfigureAudioEngine(call, result);
            case "getAudioRoute" -> result.success(detectCurrentAudioRoute());
            case "openSystemEqualizer" -> handleOpenSystemEqualizer(result);
            case "clearStreamCache" -> handleClearStreamCache(result);
            case "exportBackupFile" -> handleExportBackupFile(call, result);
            case "importBackupFile" -> handleImportBackupFile(result);
            case "fetchExploreCategories" -> handleFetchExploreCategories(call, result);
            case "fetchBrowseCategory" -> handleFetchBrowseCategory(call, result);
            case "fetchHomeShelves" -> handleFetchHomeShelves(call, result);
            case "fetchPlaylistTracks" -> handleFetchPlaylistTracks(call, result);
            case "fetchYoutubeMusicLyrics" -> handleFetchYoutubeMusicLyrics(call, result);
            case "hasLocalAudioPermission" ->
                    result.success(LocalAudioScanner.hasPermission(appContext));
            case "requestLocalAudioPermission" -> handleRequestLocalAudioPermission(result);
            case "scanLocalAudio" -> handleScanLocalAudio(call, result);
            case "cacheTrackForOffline" -> handleCacheTrackForOffline(call, result);
            case "getOfflineCacheSummary" -> handleGetOfflineCacheSummary(result);
            case "removeCachedTrack" -> handleRemoveCachedTrack(call, result);
            case "setCachedTrackPinned" -> handleSetCachedTrackPinned(call, result);
            case "clearOfflineAudioCache" -> handleClearOfflineAudioCache(result);
            case "getAppBuildInfo" -> result.success(AppUpdateHelper.getAppBuildInfo(appContext));
            case "downloadAndInstallApk" -> handleDownloadAndInstallApk(call, result);
            case "shareImageFile" -> handleShareImageFile(call, result);
            default -> result.notImplemented();
        }
    }

    private void handleSearchCatalog(MethodCall call, MethodChannel.Result result) {
        String query = call.argument("query");
        Integer limitArg = call.argument("limit");
        int limit = limitArg != null ? limitArg : 12;
        if (query == null || query.trim().isEmpty()) {
            Map<String, Object> empty = new HashMap<>();
            empty.put("tracks", new ArrayList<>());
            result.success(empty);
            return;
        }

        networkExecutor.execute(() -> {
            try {
                InnertubeMusicClient.SearchSummaryResult summary = NativeStreamRegistry.getInstance()
                        .getInnertubeClient()
                        .searchSummary(query, limit, 14);
                Map<String, Object> res = new HashMap<>();
                res.put("tracks", jsonArrayToList(summary.tracks));
                res.put("playlists", jsonArrayToList(summary.playlists));
                res.put("correctedQuery", summary.correctedQuery);
                res.put("lyricMatched", summary.lyricMatched);
                mainHandler.post(() -> result.success(res));
            } catch (Exception ex) {
                mainHandler.post(() -> result.error(
                        "SEARCH_ERROR",
                        "Native YouTube Music search failed: " + ex.getMessage(),
                        null
                ));
            }
        });
    }

    private void handleSearchPlaylists(MethodCall call, MethodChannel.Result result) {
        String query = call.argument("query");
        Integer limitArg = call.argument("limit");
        int limit = limitArg != null ? limitArg : 14;
        if (query == null || query.trim().isEmpty()) {
            Map<String, Object> empty = new HashMap<>();
            empty.put("playlists", new ArrayList<>());
            result.success(empty);
            return;
        }

        networkExecutor.execute(() -> {
            try {
                JSONArray playlists = NativeStreamRegistry.getInstance()
                        .getInnertubeClient()
                        .searchPlaylists(query, limit);
                Map<String, Object> res = new HashMap<>();
                res.put("playlists", jsonArrayToList(playlists));
                mainHandler.post(() -> result.success(res));
            } catch (Exception ex) {
                mainHandler.post(() -> result.error(
                        "PLAYLIST_SEARCH_ERROR",
                        ex.getMessage() != null ? ex.getMessage() : "Playlist search failed",
                        null
                ));
            }
        });
    }

    private void handleGetSearchSuggestions(MethodCall call, MethodChannel.Result result) {
        String query = call.argument("query");
        if (query == null || query.trim().isEmpty()) {
            Map<String, Object> empty = new HashMap<>();
            empty.put("suggestions", new ArrayList<>());
            result.success(empty);
            return;
        }
        networkExecutor.execute(() -> {
            try {
                JSONArray suggestions = NativeStreamRegistry.getInstance()
                        .getInnertubeClient()
                        .fetchSearchSuggestions(query);
                List<String> list = new ArrayList<>();
                for (int i = 0; i < suggestions.length(); i++) {
                    String s = suggestions.optString(i, "").trim();
                    if (!s.isEmpty()) list.add(s);
                }
                Map<String, Object> res = new HashMap<>();
                res.put("suggestions", list);
                mainHandler.post(() -> result.success(res));
            } catch (Exception ex) {
                Map<String, Object> empty = new HashMap<>();
                empty.put("suggestions", new ArrayList<>());
                mainHandler.post(() -> result.success(empty));
            }
        });
    }

    private void handleFetchArtistProfile(MethodCall call, MethodChannel.Result result) {
        String artistName = strArg(call, "artistName", "");
        if (artistName.isEmpty()) {
            result.success(null);
            return;
        }
        networkExecutor.execute(() -> {
            try {
                JSONObject profile = NativeStreamRegistry.getInstance()
                        .getInnertubeClient()
                        .fetchArtistProfileDetails(artistName);
                Map<String, Object> mapped = profile != null ? jsonObjectToMap(profile) : null;
                mainHandler.post(() -> result.success(mapped));
            } catch (Exception ex) {
                mainHandler.post(() -> result.success(null));
            }
        });
    }

    private void handleGetRecommendations(MethodCall call, MethodChannel.Result result) {
        String videoId = strArg(call, "videoId", "");
        String artist = strArg(call, "artist", "");
        String title = strArg(call, "title", "");
        String mood = strArg(call, "mood", "all");
        Integer limitArg = call.argument("limit");
        int limit = limitArg != null ? limitArg : 16;

        networkExecutor.execute(() -> {
            try {
                JSONArray tracks = NativeStreamRegistry.getInstance()
                        .getInnertubeClient()
                        .fetchRelatedRecommendations(videoId, artist, title, mood, limit);
                Map<String, Object> res = new HashMap<>();
                res.put("tracks", jsonArrayToList(tracks));
                mainHandler.post(() -> result.success(res));
            } catch (Exception ex) {
                mainHandler.post(() -> result.error(
                        "RECOMMEND_ERROR",
                        "Native recommendations failed: " + ex.getMessage(),
                        null
                ));
            }
        });
    }

    private void handlePlayTrack(MethodCall call, MethodChannel.Result result) {
        String trackId = strArg(call, "trackId", "");
        String title = strArg(call, "title", "RiVibe Track");
        String artist = strArg(call, "artist", "RiVibe");
        String album = strArg(call, "album", "RiVibe");
        String artworkUrl = strArg(call, "artworkUrl", "");
        String youtubeVideoId = strArg(call, "youtubeVideoId", "");
        String audioUrl = strArg(call, "audioUrl", "");
        Boolean isLiveArg = call.argument("isLiveStream");
        boolean isLive = Boolean.TRUE.equals(isLiveArg);

        String cleanVid = youtubeVideoId.replace("yt-", "").trim();
        MediaItem mediaItem = buildMediaItem(
                trackId, title, artist, album, artworkUrl, youtubeVideoId, audioUrl);
        if (mediaItem == null) {
            result.error("INVALID_TRACK", "Either youtubeVideoId or audioUrl is required", null);
            return;
        }

        final long gen = playCommandGen.incrementAndGet();
        withController(result, controller -> {
            if (gen != playCommandGen.get()) {
                result.success(buildSnapshotMap(controller));
                return;
            }
            activeTrackId = mediaItem.mediaId;
            activeVideoId = cleanVid;
            currentIsLiveStream = isLive;
            switchGraceUntilMs = System.currentTimeMillis() + 5500L;
            controller.setVolume(currentMuted ? 0f : currentVolume);
            controller.setPlayWhenReady(true);
            controller.setMediaItem(mediaItem, true);
            controller.prepare();
            controller.play();
            startProgressTicker();
            result.success(buildSnapshotMap(controller));
        });
    }

    private void handleSetUpcomingQueue(MethodCall call, MethodChannel.Result result) {
        String anchorTrackId = strArg(call, "anchorTrackId", "");
        final long gen = playCommandGen.get();
        List<Map<String, Object>> rawTracks = call.argument("tracks");
        List<MediaItem> upcomingItems = new ArrayList<>();
        String firstNextVid = "";

        if (rawTracks != null) {
            int limit = Math.min(rawTracks.size(), 10);
            for (int i = 0; i < limit; i++) {
                Map<String, Object> obj = rawTracks.get(i);
                if (obj == null) continue;
                String vid = strVal(obj.get("youtubeVideoId"), "");
                MediaItem item = buildMediaItem(
                        strVal(obj.get("trackId"), ""),
                        strVal(obj.get("title"), "RiVibe Track"),
                        strVal(obj.get("artist"), "RiVibe"),
                        strVal(obj.get("album"), "RiVibe"),
                        strVal(obj.get("artworkUrl"), ""),
                        vid,
                        strVal(obj.get("audioUrl"), "")
                );
                if (item != null) {
                    upcomingItems.add(item);
                    if (firstNextVid.isEmpty()) {
                        firstNextVid = vid;
                    }
                }
            }
        }

        if (!firstNextVid.isEmpty()) {
            prewarmVideoStream(firstNextVid);
        }

        withController(result, controller -> {
            if (gen != playCommandGen.get()) {
                result.success(null);
                return;
            }
            if (!anchorTrackId.isEmpty() && !anchorTrackId.equals(activeTrackId)) {
                result.success(null);
                return;
            }
            MediaItem currentItem = controller.getCurrentMediaItem();
            if (currentItem != null && !anchorTrackId.isEmpty() && !anchorTrackId.equals(currentItem.mediaId)) {
                result.success(null);
                return;
            }
            int count = controller.getMediaItemCount();
            if (count > 0) {
                int currentIdx = Math.max(0, controller.getCurrentMediaItemIndex());
                if (count > currentIdx + 1) {
                    controller.removeMediaItems(currentIdx + 1, count);
                }
                if (!upcomingItems.isEmpty()) {
                    controller.addMediaItems(upcomingItems);
                }
                prewarmUpcomingControllerItem(controller);
                emitQueueSnapshot(controller, activeTrackId, false);
            }
            result.success(null);
        });
    }

    private void handlePlayQueue(MethodCall call, MethodChannel.Result result) {
        String mode = strArg(call, "mode", "list");
        String playlistId = strArg(call, "playlistId", "").trim();
        int startIndex = Math.max(0, intArg(call, "startIndex", 0));
        boolean infiniteRadio = boolArg(call, "infiniteRadio", true);
        boolean hideExplicit = boolArg(call, "hideExplicit", false);
        boolean keepCurrentPlayback = boolArg(call, "keepCurrentPlayback", false);
        boolean shuffle = boolArg(call, "shuffle", false);
        boolean alreadyShuffled = boolArg(call, "alreadyShuffled", false);
        boolean playWhenReady = boolArg(call, "playWhenReady", true);

        if (!keepCurrentPlayback && knownTrackMaps.size() > 600) {
            knownTrackMaps.clear();
        }

        List<Map<String, Object>> rawTracks = call.argument("tracks");
        List<String> providedAutoplayIds = call.argument("autoplayIds");

        List<MediaItem> initialItems = new ArrayList<>();
        if (rawTracks != null) {
            for (Map<String, Object> raw : rawTracks) {
                MediaItem item = buildMediaItemFromMap(raw);
                if (item != null) {
                    initialItems.add(item);
                }
            }
        }
        if (initialItems.isEmpty()) {
            result.error("EMPTY_QUEUE", "At least one playable track is required", null);
            return;
        }

        final int clampedStart = Math.max(0, Math.min(startIndex, initialItems.size() - 1));
        final MediaItem seedItem = initialItems.get(clampedStart);
        final String seedVid = extractVideoIdFromMediaItem(seedItem);
        final long gen = playCommandGen.incrementAndGet();

        this.infiniteRadioEnabled = infiniteRadio;
        this.hideExplicitEnabled = hideExplicit;
        this.shuffleEnabled = shuffle;
        this.queueEndpoint = null;
        this.queueContinuation = null;
        this.queueSeedPlaylistId = playlistId;
        this.nextPageInFlight = false;
        this.autoplayTrackIds.clear();
        if (providedAutoplayIds != null) {
            this.autoplayTrackIds.addAll(providedAutoplayIds);
        }

        final boolean useYouTubeRadio =
                "youtube_radio".equals(mode) && initialItems.size() == 1 && !seedVid.isEmpty();

        withController(result, controller -> {
            if (gen != playCommandGen.get()) {
                result.success(buildQueueSnapshotMap(controller, activeTrackId, false));
                return;
            }

            if (useYouTubeRadio) {
                if (keepCurrentPlayback
                        && controller.getMediaItemCount() > 0
                        && controller.getCurrentMediaItem() != null
                        && seedItem.mediaId.equals(controller.getCurrentMediaItem().mediaId)) {
                    int currIdx = Math.max(0, controller.getCurrentMediaItemIndex());
                    int count = controller.getMediaItemCount();
                    if (count > currIdx + 1) {
                        controller.removeMediaItems(currIdx + 1, count);
                    }
                    activeTrackId = seedItem.mediaId;
                    activeVideoId = seedVid;
                } else {
                    activeTrackId = seedItem.mediaId;
                    activeVideoId = seedVid;
                    currentIsLiveStream = false;
                    switchGraceUntilMs = System.currentTimeMillis() + 5500L;
                    controller.setVolume(currentMuted ? 0f : currentVolume);
                    controller.setPlayWhenReady(playWhenReady);
                    controller.setMediaItems(Collections.singletonList(seedItem), 0, 0L);
                    controller.prepare();
                    if (playWhenReady) {
                        controller.play();
                    }
                    startProgressTicker();
                }

                if (isControllerAtMediaId(controller, seedItem.mediaId)) {
                    Map<String, Object> immediateSnap = buildQueueSnapshotMap(controller, activeTrackId, false);
                    sendEvent(immediateSnap);
                    result.success(immediateSnap);
                } else {
                    result.success(null);
                }

                // Velune YouTubeQueue.radio pattern: preload seed item immediately, then fetch YouTube.next + automix
                networkExecutor.execute(() -> {
                    try {
                        InnertubeJsonParser.NextPageResult nextResult =
                                NativeStreamRegistry.getInstance()
                                        .getInnertubeClient()
                                        .fetchNextPage(InnertubeJsonParser.WatchEndpointSpec.fromVideoId(seedVid), null);
                        if (nextResult == null) return;
                        mainHandler.post(() -> {
                            MediaController c = mediaController;
                            if (disposed || c == null || !c.isConnected() || gen != playCommandGen.get()) {
                                return;
                            }
                            applyInitialYouTubeRadioResult(c, seedItem, seedVid, nextResult, gen, 0);
                        });
                    } catch (Exception ignored) {
                        // Seed track continues playing cleanly even if YouTube.next fails offline.
                    }
                });
                return;
            }

            List<MediaItem> orderedItems = new ArrayList<>(initialItems);
            if (shuffle && !alreadyShuffled && orderedItems.size() - 1 - clampedStart > 1) {
                List<MediaItem> tail = new ArrayList<>(orderedItems.subList(clampedStart + 1, orderedItems.size()));
                Collections.shuffle(tail);
                orderedItems = new ArrayList<>(orderedItems.subList(0, clampedStart + 1));
                orderedItems.addAll(tail);
            }

            if (!playlistId.isEmpty() && !playlistId.startsWith("local-")) {
                queueEndpoint = InnertubeJsonParser.WatchEndpointSpec.fromPlaylistId(playlistId, "wAEB");
            }

            activeTrackId = seedItem.mediaId;
            activeVideoId = seedVid;
            currentIsLiveStream = false;
            switchGraceUntilMs = System.currentTimeMillis() + 5500L;
            controller.setVolume(currentMuted ? 0f : currentVolume);
            controller.setPlayWhenReady(playWhenReady);
            controller.setMediaItems(orderedItems, clampedStart, 0L);
            controller.prepare();
            if (playWhenReady) {
                controller.play();
            }
            startProgressTicker();

            if (isControllerAtMediaId(controller, seedItem.mediaId)) {
                prewarmUpcomingControllerItem(controller);
                Map<String, Object> snap = buildQueueSnapshotMap(controller, activeTrackId, false);
                sendEvent(snap);
                result.success(snap);
                maybeTriggerQueueContinuation(controller, false);
            } else {
                result.success(null);
            }
        });
    }

    private static boolean isControllerAtMediaId(MediaController controller, String targetId) {
        if (targetId == null || targetId.isEmpty() || controller.getMediaItemCount() == 0) {
            return false;
        }
        MediaItem curr = controller.getCurrentMediaItem();
        return curr != null && targetId.equals(curr.mediaId);
    }

    private void applyInitialYouTubeRadioResult(
            MediaController controller,
            MediaItem seedItem,
            String seedVid,
            InnertubeJsonParser.NextPageResult nextResult,
            long gen,
            int retryAttempt
    ) {
        if (!isControllerAtMediaId(controller, seedItem.mediaId) && retryAttempt < 6) {
            mainHandler.postDelayed(() -> {
                MediaController c = mediaController;
                if (disposed || c == null || !c.isConnected() || gen != playCommandGen.get()) {
                    return;
                }
                applyInitialYouTubeRadioResult(c, seedItem, seedVid, nextResult, gen, retryAttempt + 1);
            }, 180L);
            return;
        }
        queueEndpoint = nextResult.endpoint;
        queueContinuation = nextResult.continuation;

        JSONArray arr = nextResult.items;
        if (arr == null || arr.length() == 0) return;

        final boolean shuffleNow = this.shuffleEnabled;
        Set<String> existingIds = new HashSet<>();
        int existingCount = controller.getMediaItemCount();
        for (int i = 0; i < existingCount; i++) {
            existingIds.add(controller.getMediaItemAt(i).mediaId);
        }

        List<MediaItem> beforeItems = new ArrayList<>();
        List<MediaItem> afterItems = new ArrayList<>();
        boolean passedSeed = false;

        for (int i = 0; i < arr.length(); i++) {
            JSONObject obj = arr.optJSONObject(i);
            if (obj == null) continue;
            if (hideExplicitEnabled && obj.optBoolean("explicit", false)) continue;
            String vid = obj.optString("youtubeVideoId", "").trim();
            if (vid.isEmpty()) continue;
            if (vid.equals(seedVid)) {
                passedSeed = true;
                continue;
            }
            MediaItem item = buildMediaItemFromJson(obj);
            if (item == null || !existingIds.add(item.mediaId)) continue;
            autoplayTrackIds.add(item.mediaId);
            if (!shuffleNow && !passedSeed && i < nextResult.currentIndex) {
                beforeItems.add(item);
            } else {
                afterItems.add(item);
            }
        }

        if (shuffleNow && afterItems.size() > 1) {
            Collections.shuffle(afterItems);
        }

        if (!beforeItems.isEmpty()) {
            controller.addMediaItems(0, beforeItems);
        }
        if (!afterItems.isEmpty()) {
            controller.addMediaItems(afterItems);
        }
        prewarmUpcomingControllerItem(controller);
        emitQueueSnapshot(controller, activeTrackId, false);
        maybeTriggerQueueContinuation(controller, false);
    }

    private void handlePlayQueueIndex(MethodCall call, MethodChannel.Result result) {
        int index = intArg(call, "index", -1);
        withController(result, controller -> {
            int count = controller.getMediaItemCount();
            if (index < 0 || index >= count) {
                result.success(buildQueueSnapshotMap(controller, activeTrackId, false));
                return;
            }
            MediaItem target = controller.getMediaItemAt(index);
            String prevId = activeTrackId;
            activeTrackId = target.mediaId;
            activeVideoId = extractVideoIdFromMediaItem(target);
            currentIsLiveStream = false;
            switchGraceUntilMs = System.currentTimeMillis() + 5500L;
            controller.setVolume(currentMuted ? 0f : currentVolume);
            controller.setPlayWhenReady(true);
            controller.seekToDefaultPosition(index);
            controller.prepare();
            controller.play();
            startProgressTicker();
            if (isControllerAtMediaId(controller, target.mediaId)) {
                prewarmUpcomingControllerItem(controller);
                Map<String, Object> snap = buildQueueSnapshotMap(controller, prevId, false);
                sendEvent(snap);
                result.success(snap);
                maybeTriggerQueueContinuation(controller, false);
            } else {
                result.success(null);
            }
        });
    }

    private static int resolveLogicalCurrentIndex(MediaController controller, String logicalActiveTrackId) {
        int count = controller.getMediaItemCount();
        if (count == 0) return 0;
        int controllerIdx = Math.max(0, Math.min(controller.getCurrentMediaItemIndex(), count - 1));
        if (logicalActiveTrackId != null && !logicalActiveTrackId.isEmpty()) {
            MediaItem curr = controller.getCurrentMediaItem();
            if (curr == null || !logicalActiveTrackId.equals(curr.mediaId)) {
                for (int i = 0; i < count; i++) {
                    if (logicalActiveTrackId.equals(controller.getMediaItemAt(i).mediaId)) {
                        return i;
                    }
                }
            }
        }
        return controllerIdx;
    }

    private void handleSkipToNext(MethodChannel.Result result) {
        withController(result, controller -> {
            int count = controller.getMediaItemCount();
            if (count == 0) {
                result.success(null);
                return;
            }
            int currIdx = resolveLogicalCurrentIndex(controller, activeTrackId);
            if (currIdx + 1 < count) {
                MediaItem target = controller.getMediaItemAt(currIdx + 1);
                String prevId = activeTrackId;
                activeTrackId = target.mediaId;
                activeVideoId = extractVideoIdFromMediaItem(target);
                switchGraceUntilMs = System.currentTimeMillis() + 5500L;
                controller.setPlayWhenReady(true);
                controller.seekToDefaultPosition(currIdx + 1);
                controller.prepare();
                controller.play();
                startProgressTicker();
                if (isControllerAtMediaId(controller, target.mediaId)) {
                    prewarmUpcomingControllerItem(controller);
                    emitQueueSnapshot(controller, prevId, false);
                    maybeTriggerQueueContinuation(controller, false);
                }
                result.success(null);
                return;
            }
            if (controller.getRepeatMode() == Player.REPEAT_MODE_ALL) {
                MediaItem target = controller.getMediaItemAt(0);
                String prevId = activeTrackId;
                activeTrackId = target.mediaId;
                activeVideoId = extractVideoIdFromMediaItem(target);
                switchGraceUntilMs = System.currentTimeMillis() + 5500L;
                controller.setPlayWhenReady(true);
                controller.seekToDefaultPosition(0);
                controller.prepare();
                controller.play();
                startProgressTicker();
                if (isControllerAtMediaId(controller, target.mediaId)) {
                    prewarmUpcomingControllerItem(controller);
                    emitQueueSnapshot(controller, prevId, false);
                }
                result.success(null);
                return;
            }
            if (infiniteRadioEnabled && canExtendNativeQueue(controller)) {
                maybeTriggerQueueContinuation(controller, true);
                result.success(null);
                return;
            }
            // User explicitly skipped past end without radio -> wrap to index 0
            MediaItem target = controller.getMediaItemAt(0);
            String prevId = activeTrackId;
            activeTrackId = target.mediaId;
            activeVideoId = extractVideoIdFromMediaItem(target);
            switchGraceUntilMs = System.currentTimeMillis() + 5500L;
            controller.setPlayWhenReady(true);
            controller.seekToDefaultPosition(0);
            controller.prepare();
            controller.play();
            startProgressTicker();
            if (isControllerAtMediaId(controller, target.mediaId)) {
                prewarmUpcomingControllerItem(controller);
                emitQueueSnapshot(controller, prevId, false);
            }
            result.success(null);
        });
    }

    private void handleSkipToPrevious(MethodCall call, MethodChannel.Result result) {
        boolean forcePrevious = boolArg(call, "forcePrevious", false);
        withController(result, controller -> {
            int count = controller.getMediaItemCount();
            if (count == 0) {
                result.success(null);
                return;
            }
            int currIdx = resolveLogicalCurrentIndex(controller, activeTrackId);
            if (!forcePrevious && currIdx == controller.getCurrentMediaItemIndex()
                    && controller.getCurrentPosition() > 3000L) {
                controller.seekTo(0L);
                emitPlaybackState(controller);
                result.success(null);
                return;
            }
            if (currIdx > 0) {
                MediaItem target = controller.getMediaItemAt(currIdx - 1);
                String prevId = activeTrackId;
                activeTrackId = target.mediaId;
                activeVideoId = extractVideoIdFromMediaItem(target);
                switchGraceUntilMs = System.currentTimeMillis() + 5500L;
                controller.setPlayWhenReady(true);
                controller.seekToDefaultPosition(currIdx - 1);
                controller.prepare();
                controller.play();
                startProgressTicker();
                if (isControllerAtMediaId(controller, target.mediaId)) {
                    prewarmUpcomingControllerItem(controller);
                    emitQueueSnapshot(controller, prevId, false);
                }
            } else if (controller.getRepeatMode() == Player.REPEAT_MODE_ALL && count > 1) {
                int lastIdx = count - 1;
                MediaItem target = controller.getMediaItemAt(lastIdx);
                String prevId = activeTrackId;
                activeTrackId = target.mediaId;
                activeVideoId = extractVideoIdFromMediaItem(target);
                switchGraceUntilMs = System.currentTimeMillis() + 5500L;
                controller.setPlayWhenReady(true);
                controller.seekToDefaultPosition(lastIdx);
                controller.prepare();
                controller.play();
                startProgressTicker();
                if (isControllerAtMediaId(controller, target.mediaId)) {
                    prewarmUpcomingControllerItem(controller);
                    emitQueueSnapshot(controller, prevId, false);
                }
            } else {
                controller.seekTo(0L);
                emitPlaybackState(controller);
            }
            result.success(null);
        });
    }

    private void handleAddToQueue(MethodCall call, MethodChannel.Result result) {
        List<Map<String, Object>> rawTracks = call.argument("tracks");
        if (rawTracks == null || rawTracks.isEmpty()) {
            result.success(null);
            return;
        }
        List<MediaItem> additions = new ArrayList<>();
        for (Map<String, Object> raw : rawTracks) {
            MediaItem item = buildMediaItemFromMap(raw);
            if (item != null) additions.add(item);
        }
        if (additions.isEmpty()) {
            result.success(null);
            return;
        }
        withController(result, controller -> {
            if (controller.getMediaItemCount() == 0) {
                MediaItem first = additions.get(0);
                activeTrackId = first.mediaId;
                activeVideoId = extractVideoIdFromMediaItem(first);
                for (MediaItem item : additions) autoplayTrackIds.remove(item.mediaId);
                controller.setMediaItems(additions, 0, 0L);
                controller.prepare();
                controller.play();
                emitQueueSnapshot(controller, "", false);
                result.success(null);
                return;
            }

            int currIdx = Math.max(0, controller.getCurrentMediaItemIndex());
            for (MediaItem item : additions) {
                autoplayTrackIds.remove(item.mediaId);
                removeUpcomingAutoplayDuplicate(controller, currIdx, item.mediaId);
            }
            int insertIdx = findFirstUpcomingAutoplayIndex(controller, currIdx);
            controller.addMediaItems(insertIdx, additions);
            prewarmUpcomingControllerItem(controller);
            emitQueueSnapshot(controller, activeTrackId, false);
            result.success(null);
        });
    }

    private void handlePlayNext(MethodCall call, MethodChannel.Result result) {
        List<Map<String, Object>> rawTracks = call.argument("tracks");
        if (rawTracks == null || rawTracks.isEmpty()) {
            result.success(null);
            return;
        }
        List<MediaItem> additions = new ArrayList<>();
        for (Map<String, Object> raw : rawTracks) {
            MediaItem item = buildMediaItemFromMap(raw);
            if (item != null) additions.add(item);
        }
        if (additions.isEmpty()) {
            result.success(null);
            return;
        }
        withController(result, controller -> {
            if (controller.getMediaItemCount() == 0) {
                MediaItem first = additions.get(0);
                activeTrackId = first.mediaId;
                activeVideoId = extractVideoIdFromMediaItem(first);
                for (MediaItem item : additions) autoplayTrackIds.remove(item.mediaId);
                controller.setMediaItems(additions, 0, 0L);
                controller.prepare();
                controller.play();
                emitQueueSnapshot(controller, "", false);
                result.success(null);
                return;
            }
            int currIdx = Math.max(0, controller.getCurrentMediaItemIndex());
            for (MediaItem item : additions) {
                autoplayTrackIds.remove(item.mediaId);
                removeUpcomingAutoplayDuplicate(controller, currIdx, item.mediaId);
            }
            int insertIdx = Math.min(controller.getMediaItemCount(), currIdx + 1);
            controller.addMediaItems(insertIdx, additions);
            prewarmUpcomingControllerItem(controller);
            emitQueueSnapshot(controller, activeTrackId, false);
            result.success(null);
        });
    }

    private void handleRemoveFromQueue(MethodCall call, MethodChannel.Result result) {
        int index = intArg(call, "index", -1);
        withController(result, controller -> {
            int count = controller.getMediaItemCount();
            if (index < 0 || index >= count) {
                result.success(null);
                return;
            }
            String removedId = controller.getMediaItemAt(index).mediaId;
            autoplayTrackIds.remove(removedId);
            if (count == 1) {
                activeTrackId = "";
                activeVideoId = "";
                currentIsLiveStream = false;
                queueEndpoint = null;
                queueContinuation = null;
                controller.stop();
                controller.clearMediaItems();
                emitQueueSnapshot(controller, removedId, false);
                result.success(null);
                return;
            }
            int currIdx = Math.max(0, controller.getCurrentMediaItemIndex());
            boolean removingCurrent = (index == currIdx);
            boolean wasPlaying = controller.isPlaying() || controller.getPlayWhenReady();
            String prevId = activeTrackId;
            controller.removeMediaItem(index);
            if (removingCurrent) {
                MediaItem nextCurrent = controller.getCurrentMediaItem();
                if (nextCurrent != null) {
                    activeTrackId = nextCurrent.mediaId;
                    activeVideoId = extractVideoIdFromMediaItem(nextCurrent);
                    if (wasPlaying) {
                        controller.prepare();
                        controller.play();
                    }
                }
            }
            prewarmUpcomingControllerItem(controller);
            emitQueueSnapshot(controller, removingCurrent ? prevId : activeTrackId, false);
            result.success(null);
        });
    }

    private void handleMoveQueueItem(MethodCall call, MethodChannel.Result result) {
        int fromIndex = intArg(call, "fromIndex", -1);
        int toIndex = intArg(call, "toIndex", -1);
        withController(result, controller -> {
            int count = controller.getMediaItemCount();
            if (fromIndex >= 0 && fromIndex < count && toIndex >= 0 && toIndex < count && fromIndex != toIndex) {
                controller.moveMediaItem(fromIndex, toIndex);
                prewarmUpcomingControllerItem(controller);
                emitQueueSnapshot(controller, activeTrackId, false);
            }
            result.success(null);
        });
    }

    private void handleClearUpcomingQueue(MethodChannel.Result result) {
        withController(result, controller -> {
            int count = controller.getMediaItemCount();
            if (count > 1) {
                int currIdx = Math.max(0, Math.min(controller.getCurrentMediaItemIndex(), count - 1));
                if (count > currIdx + 1) {
                    controller.removeMediaItems(currIdx + 1, count);
                }
                if (currIdx > 0) {
                    controller.removeMediaItems(0, currIdx);
                }
            }
            queueContinuation = null;
            autoplayTrackIds.clear();
            emitQueueSnapshot(controller, activeTrackId, false);
            result.success(null);
        });
    }

    private void handleReorderUpcomingQueue(MethodCall call, MethodChannel.Result result) {
        List<Map<String, Object>> rawTracks = call.argument("tracks");
        String anchorTrackId = strArg(call, "anchorTrackId", "").trim();
        boolean shuffleUpdate = boolArg(call, "shuffle", this.shuffleEnabled);
        this.shuffleEnabled = shuffleUpdate;
        withController(result, controller -> {
            int count = controller.getMediaItemCount();
            if (count == 0) {
                result.success(buildQueueSnapshotMap(controller, activeTrackId, false));
                return;
            }
            int currIdx = Math.max(0, Math.min(controller.getCurrentMediaItemIndex(), count - 1));
            MediaItem currItem = controller.getMediaItemAt(currIdx);
            String currId = currItem.mediaId != null ? currItem.mediaId : "";

            // Guard against race where playback already transitioned past anchorTrackId:
            // never re-insert current track into Up Next or clobber post-transition queue order.
            if (!anchorTrackId.isEmpty() && !currId.isEmpty() && !anchorTrackId.equals(currId)) {
                int upcomingCount = count - (currIdx + 1);
                if (shuffleUpdate && upcomingCount > 1) {
                    List<MediaItem> existingUpcoming = new ArrayList<>(upcomingCount);
                    for (int i = currIdx + 1; i < count; i++) {
                        existingUpcoming.add(controller.getMediaItemAt(i));
                    }
                    Collections.shuffle(existingUpcoming);
                    controller.replaceMediaItems(currIdx + 1, count, existingUpcoming);
                }
                prewarmUpcomingControllerItem(controller);
                Map<String, Object> snap = buildQueueSnapshotMap(controller, activeTrackId, false);
                sendEvent(snap);
                result.success(snap);
                return;
            }

            List<MediaItem> nextUpcoming = new ArrayList<>();
            if (rawTracks != null && !rawTracks.isEmpty()) {
                Set<String> seenUpcomingIds = new HashSet<>();
                for (Map<String, Object> raw : rawTracks) {
                    MediaItem item = buildMediaItemFromMap(raw);
                    if (item == null) continue;
                    String id = item.mediaId != null ? item.mediaId : "";
                    if (!currId.isEmpty() && id.equals(currId)) continue;
                    if (!id.isEmpty() && !seenUpcomingIds.add(id)) continue;
                    nextUpcoming.add(item);
                }
            }
            controller.replaceMediaItems(currIdx + 1, count, nextUpcoming);
            prewarmUpcomingControllerItem(controller);
            Map<String, Object> snap = buildQueueSnapshotMap(controller, activeTrackId, false);
            sendEvent(snap);
            result.success(snap);
        });
    }

    private void handleSetInfiniteRadio(MethodCall call, MethodChannel.Result result) {
        this.infiniteRadioEnabled = boolArg(call, "enabled", true);
        MediaController controller = mediaController;
        if (controller != null && controller.isConnected() && this.infiniteRadioEnabled) {
            maybeTriggerQueueContinuation(controller, false);
        }
        result.success(null);
    }

    private void handleSetHideExplicit(MethodCall call, MethodChannel.Result result) {
        this.hideExplicitEnabled = boolArg(call, "enabled", false);
        result.success(null);
    }

    private void handleGetQueueSnapshot(MethodChannel.Result result) {
        withController(result, controller -> result.success(buildQueueSnapshotMap(controller, activeTrackId, false)));
    }

    private static void removeUpcomingAutoplayDuplicate(
            MediaController controller,
            int currIdx,
            String trackId
    ) {
        // Not strictly limited to autoplay in case user queues an autoplay track earlier in Up Next
        for (int i = controller.getMediaItemCount() - 1; i > currIdx; i--) {
            if (trackId.equals(controller.getMediaItemAt(i).mediaId)) {
                controller.removeMediaItem(i);
            }
        }
    }

    private int findFirstUpcomingAutoplayIndex(MediaController controller, int currIdx) {
        int count = controller.getMediaItemCount();
        for (int i = currIdx + 1; i < count; i++) {
            if (autoplayTrackIds.contains(controller.getMediaItemAt(i).mediaId)) {
                return i;
            }
        }
        return count;
    }

    private boolean canExtendNativeQueue(MediaController controller) {
        if (queueContinuation != null && !queueContinuation.isEmpty()) return true;
        if (queueEndpoint != null && !queueEndpoint.isEmpty()) return true;
        if (queueSeedPlaylistId != null && !queueSeedPlaylistId.isEmpty() && !queueSeedPlaylistId.startsWith("local-")) {
            return true;
        }
        int count = controller.getMediaItemCount();
        for (int i = count - 1; i >= 0; i--) {
            if (!extractVideoIdFromMediaItem(controller.getMediaItemAt(i)).isEmpty()) {
                return true;
            }
        }
        return false;
    }

    private void maybeTriggerQueueContinuation(MediaController controller, boolean advanceAndPlayOnAppend) {
        if (!infiniteRadioEnabled) return;
        if (controller.getRepeatMode() != Player.REPEAT_MODE_OFF) return;
        int count = controller.getMediaItemCount();
        if (count == 0) return;

        int currIdx = Math.max(0, Math.min(controller.getCurrentMediaItemIndex(), count - 1));
        int remaining = count - 1 - currIdx;

        final String token = this.queueContinuation;
        final boolean hasContinuation = token != null && !token.isEmpty();
        if (hasContinuation) {
            if (!advanceAndPlayOnAppend && remaining > 5) return;
        } else {
            if (!advanceAndPlayOnAppend && remaining > 1) return;
        }
        if (nextPageInFlight) return;

        InnertubeJsonParser.WatchEndpointSpec targetEndpoint = this.queueEndpoint;
        String targetContinuation = hasContinuation ? token : null;

        if (!hasContinuation && (targetEndpoint == null || targetEndpoint.isEmpty())) {
            String seedVid = extractVideoIdFromMediaItem(controller.getMediaItemAt(currIdx));
            if (seedVid.isEmpty()) {
                for (int i = count - 1; i >= 0; i--) {
                    seedVid = extractVideoIdFromMediaItem(controller.getMediaItemAt(i));
                    if (!seedVid.isEmpty()) break;
                }
            }
            if (seedVid.isEmpty()) {
                if (advanceAndPlayOnAppend) {
                    Map<String, Object> ended = new HashMap<>();
                    ended.put("type", "playbackEnded");
                    ended.put("trackId", activeTrackId);
                    sendEvent(ended);
                }
                return;
            }
            targetEndpoint = InnertubeJsonParser.WatchEndpointSpec.fromVideoId(seedVid);
        }

        final long gen = playCommandGen.get();
        final InnertubeJsonParser.WatchEndpointSpec reqEndpoint = targetEndpoint;
        final String reqContinuation = targetContinuation;
        nextPageInFlight = true;

        networkExecutor.execute(() -> {
            try {
                InnertubeJsonParser.NextPageResult res =
                        NativeStreamRegistry.getInstance()
                                .getInnertubeClient()
                                .fetchNextPage(reqEndpoint, reqContinuation);
                mainHandler.post(() -> {
                    nextPageInFlight = false;
                    MediaController c = mediaController;
                    if (disposed || c == null || !c.isConnected() || gen != playCommandGen.get()) {
                        return;
                    }
                    queueEndpoint = res != null && res.endpoint != null ? res.endpoint : reqEndpoint;
                    queueContinuation = res != null ? res.continuation : null;

                    int existingCount = c.getMediaItemCount();
                    Set<String> existingIds = new HashSet<>();
                    for (int i = 0; i < existingCount; i++) {
                        existingIds.add(c.getMediaItemAt(i).mediaId);
                    }

                    List<MediaItem> additions = new ArrayList<>();
                    if (res != null && res.items != null) {
                        for (int i = 0; i < res.items.length(); i++) {
                            JSONObject obj = res.items.optJSONObject(i);
                            if (obj == null) continue;
                            if (hideExplicitEnabled && obj.optBoolean("explicit", false)) continue;
                            MediaItem item = buildMediaItemFromJson(obj);
                            if (item != null && existingIds.add(item.mediaId)) {
                                autoplayTrackIds.add(item.mediaId);
                                additions.add(item);
                            }
                        }
                    }

                    if (!additions.isEmpty()) {
                        if (this.shuffleEnabled && additions.size() > 1) {
                            Collections.shuffle(additions);
                        }
                        c.addMediaItems(additions);
                        prewarmUpcomingControllerItem(c);
                        emitQueueSnapshot(c, activeTrackId, false);
                        if (advanceAndPlayOnAppend && c.getMediaItemCount() > existingCount) {
                            MediaItem nextTarget = c.getMediaItemAt(existingCount);
                            String prevId = activeTrackId;
                            activeTrackId = nextTarget.mediaId;
                            activeVideoId = extractVideoIdFromMediaItem(nextTarget);
                            switchGraceUntilMs = System.currentTimeMillis() + 5500L;
                            c.setPlayWhenReady(true);
                            c.seekToDefaultPosition(existingCount);
                            c.prepare();
                            c.play();
                            startProgressTicker();
                            emitQueueSnapshot(c, prevId, true);
                        }
                    } else if (advanceAndPlayOnAppend) {
                        Map<String, Object> ended = new HashMap<>();
                        ended.put("type", "playbackEnded");
                        ended.put("trackId", activeTrackId);
                        sendEvent(ended);
                    }
                });
            } catch (Exception ex) {
                mainHandler.post(() -> {
                    nextPageInFlight = false;
                    if (advanceAndPlayOnAppend && gen == playCommandGen.get()) {
                        Map<String, Object> ended = new HashMap<>();
                        ended.put("type", "playbackEnded");
                        ended.put("trackId", activeTrackId);
                        sendEvent(ended);
                    }
                });
            }
        });
    }

    private void handleSetRepeatMode(MethodCall call, MethodChannel.Result result) {
        String mode = strArg(call, "mode", "off");
        int repeatInt = switch (mode) {
            case "one" -> Player.REPEAT_MODE_ONE;
            case "all" -> Player.REPEAT_MODE_ALL;
            default -> Player.REPEAT_MODE_OFF;
        };
        withController(result, controller -> {
            controller.setRepeatMode(repeatInt);
            emitQueueSnapshot(controller, activeTrackId, false);
            result.success(null);
        });
    }

    private void handlePause(MethodChannel.Result result) {
        switchGraceUntilMs = 0L;
        withController(result, controller -> {
            controller.pause();
            emitPlaybackState(controller);
            result.success(null);
        });
    }

    private void handleResume(MethodChannel.Result result) {
        switchGraceUntilMs = System.currentTimeMillis() + 5500L;
        withController(result, controller -> {
            controller.setVolume(currentMuted ? 0f : currentVolume);
            controller.setPlayWhenReady(true);
            if (controller.getPlaybackState() == Player.STATE_IDLE
                    && controller.getMediaItemCount() > 0) {
                controller.prepare();
            }
            controller.play();
            startProgressTicker();
            emitPlaybackState(controller);
            result.success(null);
        });
    }

    private void handleSeekTo(MethodCall call, MethodChannel.Result result) {
        Number posNum = call.argument("positionSec");
        double posSec = posNum != null ? posNum.doubleValue() : 0.0;
        long targetMs = Math.max(0L, Math.round(posSec * 1000.0));
        withController(result, controller -> {
            MediaItem currItem = controller.getMediaItemCount() > 0 ? controller.getCurrentMediaItem() : null;
            String resolvedId = (currItem != null && currItem.mediaId != null && !currItem.mediaId.isEmpty())
                    ? currItem.mediaId
                    : activeTrackId;
            pendingSeekTargetMs = targetMs;
            pendingSeekTrackId = resolvedId != null ? resolvedId : "";
            pendingSeekUntilMs = System.currentTimeMillis() + 2500L;
            controller.seekTo(targetMs);
            emitPlaybackState(controller);
            result.success(null);
        });
    }

    private void handleSetVolume(MethodCall call, MethodChannel.Result result) {
        Number volNum = call.argument("volume");
        Boolean muted = call.argument("muted");
        if (volNum != null) {
            currentVolume = Math.max(0f, Math.min(1f, volNum.floatValue()));
        }
        if (muted != null) {
            currentMuted = muted;
        }
        withController(result, controller -> {
            controller.setVolume(currentMuted ? 0f : currentVolume);
            result.success(null);
        });
    }

    private void handleStop(MethodChannel.Result result) {
        switchGraceUntilMs = 0L;
        final long gen = playCommandGen.incrementAndGet();
        withController(result, controller -> {
            if (gen != playCommandGen.get()) {
                result.success(null);
                return;
            }
            activeTrackId = "";
            activeVideoId = "";
            currentIsLiveStream = false;
            queueEndpoint = null;
            queueContinuation = null;
            queueSeedPlaylistId = "";
            nextPageInFlight = false;
            autoplayTrackIds.clear();
            controller.stop();
            controller.clearMediaItems();
            emitQueueSnapshot(controller, "", false);
            emitPlaybackState(controller);
            result.success(null);
        });
    }

    private void handleGetPlaybackState(MethodChannel.Result result) {
        withController(result, controller -> result.success(buildSnapshotMap(controller)));
    }

    private void handleMinimizeApp(MethodChannel.Result result) {
        mainHandler.post(() -> {
            activity.moveTaskToBack(true);
            result.success(null);
        });
    }

    private void handleConfigureAudioEngine(MethodCall call, MethodChannel.Result result) {
        int crossfadeSec = intArg(call, "crossfadeSec", 0);
        boolean gapless = boolArg(call, "gapless", true);
        boolean skipSilence = boolArg(call, "skipSilence", false);
        boolean loudnessNorm = boolArg(call, "loudnessNormalization", false);
        String audioQuality = strArg(call, "audioQuality", "AUTO");
        double speed = doubleArg(call, "playbackSpeed", 1.0);
        double pitchRatio;
        Number pitchArg = call.argument("pitch");
        if (pitchArg != null) {
            pitchRatio = pitchArg.doubleValue();
        } else {
            Number semiArg = call.argument("pitchSemitones");
            pitchRatio = semiArg != null ? Math.pow(2.0, semiArg.doubleValue() / 12.0) : 1.0;
        }
        String contentCountry = strArg(call, "contentCountry", "AUTO");
        int bassBoostStrength = intArg(call, "bassBoostStrength", 0);
        int reverbPreset = intArg(call, "reverbPreset", 0);
        boolean smartCrossfade = boolArg(call, "smartCrossfade", false);

        AudioQualityConfig.AudioEngineConfig cfg = new AudioQualityConfig.AudioEngineConfig(
                crossfadeSec,
                gapless,
                skipSilence,
                loudnessNorm,
                audioQuality,
                AudioQualityConfig.clampSpeed(speed),
                AudioQualityConfig.clampPitchRatio(pitchRatio),
                contentCountry,
                bassBoostStrength,
                reverbPreset,
                smartCrossfade
        );

        NativeStreamRegistry.getInstance().updateAudioConfig(cfg);
        MediaController controller = mediaController;
        if (controller != null && controller.isConnected()) {
            controller.sendCustomCommand(
                    RiVibePlaybackService.APPLY_AUDIO_CONFIG_COMMAND,
                    AudioConfigBundle.toBundle(cfg)
            );
        }
        result.success(null);
    }

    private void handleOpenSystemEqualizer(MethodChannel.Result result) {
        mainHandler.post(() -> {
            int sessionId = C.AUDIO_SESSION_ID_UNSET;
            MediaController controller = mediaController;
            if (controller != null && controller.isConnected()) {
                sessionId = controller.getAudioSessionId();
            }
            if (sessionId == C.AUDIO_SESSION_ID_UNSET || sessionId <= 0) {
                sessionId = NativeStreamRegistry.getInstance().getActiveAudioSessionId();
            }

            Intent intent = new Intent(AudioEffect.ACTION_DISPLAY_AUDIO_EFFECT_CONTROL_PANEL);
            intent.putExtra(AudioEffect.EXTRA_PACKAGE_NAME, appContext.getPackageName());
            intent.putExtra(AudioEffect.EXTRA_CONTENT_TYPE, AudioEffect.CONTENT_TYPE_MUSIC);
            if (sessionId != C.AUDIO_SESSION_ID_UNSET && sessionId > 0) {
                intent.putExtra(AudioEffect.EXTRA_AUDIO_SESSION, sessionId);
            }

            if (appContext.getPackageManager().resolveActivity(intent, 0) == null) {
                result.success(false);
                return;
            }
            try {
                activity.startActivityForResult(intent, REQ_CODE_EQUALIZER);
                result.success(true);
            } catch (ActivityNotFoundException | SecurityException ex) {
                result.success(false);
            }
        });
    }

    private void handleClearStreamCache(MethodChannel.Result result) {
        NativeStreamRegistry.getInstance().clearStreamCache();
        YouTubeIframeEngine.getInstance(appContext).clearWebCache();
        networkExecutor.execute(() -> {
            pruneTempAndWebCaches(appContext, true);
            mainHandler.post(() -> result.success(null));
        });
    }

    /**
     * Prunes ephemeral Chromium WebView HTTP/code caches and expired temp artifacts without
     * ever touching persisted offline music under filesDir/offline_audio.
     */
    private static void pruneTempAndWebCaches(@NonNull Context ctx, boolean forceFull) {
        try {
            File cacheDir = ctx.getCacheDir();
            if (cacheDir != null) {
                deleteDirContents(new File(cacheDir, "WebView"), forceFull ? 0L : 6 * 3600_000L);
                deleteDirContents(new File(cacheDir, "shared_cards"), forceFull ? 0L : 30 * 60_000L);
                if (forceFull) {
                    deleteDirContents(new File(cacheDir, "libCachedImageData"), 0L);
                }
            }
            File webViewRoot = new File(ctx.getApplicationInfo().dataDir, "app_webview");
            if (webViewRoot.exists() && webViewRoot.isDirectory()) {
                long maxAge = forceFull ? 0L : 12 * 3600_000L;
                deleteDirContents(new File(webViewRoot, "Cache"), maxAge);
                deleteDirContents(new File(webViewRoot, "Code Cache"), maxAge);
                File defaultProfile = new File(webViewRoot, "Default");
                if (defaultProfile.exists() && defaultProfile.isDirectory()) {
                    deleteDirContents(new File(defaultProfile, "Cache"), maxAge);
                    deleteDirContents(new File(defaultProfile, "Code Cache"), maxAge);
                    deleteDirContents(new File(defaultProfile, "GPUCache"), maxAge);
                }
            }
        } catch (RuntimeException ignored) {}
    }

    private static void deleteDirContents(@Nullable File dir, long minAgeMs) {
        if (dir == null || !dir.exists() || !dir.isDirectory()) return;
        File[] children = dir.listFiles();
        if (children == null) return;
        long cutoff = minAgeMs <= 0L ? Long.MAX_VALUE : (System.currentTimeMillis() - minAgeMs);
        for (File child : children) {
            if (child.isDirectory()) {
                deleteDirContents(child, minAgeMs);
                String[] remaining = child.list();
                if (remaining == null || remaining.length == 0) {
                    //noinspection ResultOfMethodCallIgnored
                    child.delete();
                }
            } else if (child.lastModified() <= cutoff) {
                //noinspection ResultOfMethodCallIgnored
                child.delete();
            }
        }
    }

    private void handleFetchYoutubeMusicLyrics(MethodCall call, MethodChannel.Result result) {
        String videoId = strArg(call, "videoId", "");
        if (videoId.trim().isEmpty()) {
            result.success(null);
            return;
        }
        networkExecutor.execute(() -> {
            try {
                JSONObject data = NativeStreamRegistry.getInstance()
                        .getInnertubeClient()
                        .fetchLyricsForVideo(videoId);
                Map<String, Object> res = data != null ? jsonObjectToMap(data) : null;
                mainHandler.post(() -> result.success(res));
            } catch (Exception ex) {
                mainHandler.post(() -> result.success(null));
            }
        });
    }

    private void handleFetchExploreCategories(MethodCall call, MethodChannel.Result result) {
        String countryCode = strArg(call, "countryCode", "");
        networkExecutor.execute(() -> {
            try {
                JSONArray cats = NativeStreamRegistry.getInstance()
                        .getInnertubeClient()
                        .fetchExploreCategories(countryCode);
                Map<String, Object> res = new HashMap<>();
                res.put("categories", jsonArrayToList(cats));
                mainHandler.post(() -> result.success(res));
            } catch (Exception ex) {
                mainHandler.post(() -> result.error(
                        "EXPLORE_ERROR",
                        ex.getMessage() != null ? ex.getMessage() : "Failed to load categories",
                        null
                ));
            }
        });
    }

    private void handleFetchBrowseCategory(MethodCall call, MethodChannel.Result result) {
        String browseId = strArg(call, "browseId", "");
        String params = strArg(call, "params", "");
        String fallbackQuery = strArg(call, "fallbackQuery", "");
        int limit = Math.max(1, intArg(call, "limit", 24));
        networkExecutor.execute(() -> {
            try {
                JSONObject data = NativeStreamRegistry.getInstance()
                        .getInnertubeClient()
                        .fetchBrowseCategory(browseId, params, fallbackQuery, limit);
                Map<String, Object> res = jsonObjectToMap(data);
                mainHandler.post(() -> result.success(res));
            } catch (Exception ex) {
                mainHandler.post(() -> result.error(
                        "BROWSE_CATEGORY_ERROR",
                        ex.getMessage() != null ? ex.getMessage() : "Failed to load category",
                        null
                ));
            }
        });
    }

    private void handleFetchHomeShelves(MethodCall call, MethodChannel.Result result) {
        String countryCode = strArg(call, "countryCode", "");
        networkExecutor.execute(() -> {
            try {
                JSONArray shelves = NativeStreamRegistry.getInstance()
                        .getInnertubeClient()
                        .fetchHomeShelves(countryCode);
                Map<String, Object> res = new HashMap<>();
                res.put("shelves", jsonArrayToList(shelves));
                mainHandler.post(() -> result.success(res));
            } catch (Exception ex) {
                mainHandler.post(() -> result.error(
                        "HOME_SHELVES_ERROR",
                        ex.getMessage() != null ? ex.getMessage() : "Failed to load home shelves",
                        null
                ));
            }
        });
    }

    private void handleFetchPlaylistTracks(MethodCall call, MethodChannel.Result result) {
        String playlistId = strArg(call, "playlistId", "");
        String browseId = strArg(call, "browseId", "");
        int limit = Math.max(1, intArg(call, "limit", 300));
        networkExecutor.execute(() -> {
            try {
                JSONObject data = NativeStreamRegistry.getInstance()
                        .getInnertubeClient()
                        .fetchPlaylistTracks(playlistId, browseId, limit);
                Map<String, Object> res = jsonObjectToMap(data);
                mainHandler.post(() -> result.success(res));
            } catch (Exception ex) {
                mainHandler.post(() -> result.error(
                        "PLAYLIST_ERROR",
                        ex.getMessage() != null ? ex.getMessage() : "Failed to load playlist",
                        null
                ));
            }
        });
    }

    private void handleExportBackupFile(MethodCall call, MethodChannel.Result result) {
        if (pendingBackupResult != null) {
            result.error("BACKUP_BUSY", "A backup operation is already in progress", null);
            return;
        }
        String jsonPayload = call.argument("jsonPayload");
        if (jsonPayload == null) {
            result.error("INVALID_ARGS", "jsonPayload is required", null);
            return;
        }
        String rawName = strArg(call, "fileName", "rivibe-backup.json").trim();
        String safeFileName = rawName.isEmpty() ? "rivibe-backup.json" : rawName;

        Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        intent.setType("application/json");
        intent.putExtra(Intent.EXTRA_TITLE, safeFileName);

        pendingBackupResult = result;
        pendingBackupJson = jsonPayload;
        pendingBackupOp = BACKUP_OP_EXPORT;

        mainHandler.post(() -> {
            try {
                activity.startActivityForResult(intent, REQ_CODE_EXPORT_BACKUP);
            } catch (ActivityNotFoundException | SecurityException ex) {
                MethodChannel.Result res = pendingBackupResult;
                pendingBackupResult = null;
                pendingBackupJson = null;
                pendingBackupOp = BACKUP_OP_NONE;
                if (res != null) {
                    res.success(false);
                }
            }
        });
    }

    private void handleImportBackupFile(MethodChannel.Result result) {
        if (pendingBackupResult != null) {
            result.error("BACKUP_BUSY", "A backup operation is already in progress", null);
            return;
        }

        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        intent.setType("*/*");
        intent.putExtra(
                Intent.EXTRA_MIME_TYPES,
                new String[] { "application/json", "text/plain", "application/octet-stream" }
        );

        pendingBackupResult = result;
        pendingBackupJson = null;
        pendingBackupOp = BACKUP_OP_IMPORT;

        mainHandler.post(() -> {
            try {
                activity.startActivityForResult(intent, REQ_CODE_IMPORT_BACKUP);
            } catch (ActivityNotFoundException | SecurityException ex) {
                MethodChannel.Result res = pendingBackupResult;
                pendingBackupResult = null;
                pendingBackupJson = null;
                pendingBackupOp = BACKUP_OP_NONE;
                if (res != null) {
                    res.success(null);
                }
            }
        });
    }

    public boolean handleActivityResult(int requestCode, int resultCode, @Nullable Intent data) {
        if (requestCode == REQ_CODE_EQUALIZER) {
            return true;
        }
        if (requestCode != REQ_CODE_EXPORT_BACKUP && requestCode != REQ_CODE_IMPORT_BACKUP) {
            return false;
        }

        MethodChannel.Result res = pendingBackupResult;
        String payload = pendingBackupJson;
        pendingBackupResult = null;
        pendingBackupJson = null;
        pendingBackupOp = BACKUP_OP_NONE;

        if (res == null) {
            return true;
        }

        if (resultCode != Activity.RESULT_OK || data == null || data.getData() == null) {
            if (requestCode == REQ_CODE_EXPORT_BACKUP) {
                res.success(false);
            } else {
                res.success(null);
            }
            return true;
        }

        Uri uri = data.getData();
        ContentResolver resolver = appContext.getContentResolver();

        if (requestCode == REQ_CODE_EXPORT_BACKUP) {
            String content = payload != null ? payload : "";
            networkExecutor.execute(() -> {
                try (OutputStream out = openTruncatedOutputStream(resolver, uri)) {
                    if (out == null) {
                        mainHandler.post(() -> res.error("EXPORT_ERROR", "Unable to open backup destination", null));
                        return;
                    }
                    out.write(content.getBytes(StandardCharsets.UTF_8));
                    out.flush();
                    mainHandler.post(() -> res.success(true));
                } catch (Exception ex) {
                    mainHandler.post(() -> res.error(
                            "EXPORT_ERROR",
                            ex.getMessage() != null ? ex.getMessage() : "Failed to export backup",
                            null
                    ));
                }
            });
            return true;
        }

        networkExecutor.execute(() -> {
            try (InputStream in = resolver.openInputStream(uri)) {
                if (in == null) {
                    mainHandler.post(() -> res.error("IMPORT_ERROR", "Unable to open selected backup file", null));
                    return;
                }
                ByteArrayOutputStream buffer = new ByteArrayOutputStream();
                byte[] chunk = new byte[8192];
                int total = 0;
                int read;
                while ((read = in.read(chunk)) != -1) {
                    total += read;
                    if (total > MAX_BACKUP_BYTES) {
                        mainHandler.post(() -> res.error("IMPORT_TOO_LARGE", "Backup file exceeds 16 MB limit", null));
                        return;
                    }
                    buffer.write(chunk, 0, read);
                }
                String text = buffer.toString(StandardCharsets.UTF_8.name());
                mainHandler.post(() -> res.success(text));
            } catch (Exception ex) {
                mainHandler.post(() -> res.error(
                        "IMPORT_ERROR",
                        ex.getMessage() != null ? ex.getMessage() : "Failed to read backup file",
                        null
                ));
            }
        });
        return true;
    }

    private void handleRequestLocalAudioPermission(MethodChannel.Result result) {
        if (LocalAudioScanner.hasPermission(appContext)) {
            result.success(true);
            return;
        }
        if (pendingAudioPermissionResult != null) {
            pendingAudioPermissionResult.success(false);
            pendingAudioPermissionResult = null;
        }
        pendingAudioPermissionResult = result;
        mainHandler.post(() -> ActivityCompat.requestPermissions(
                activity,
                new String[]{LocalAudioScanner.requiredPermission()},
                REQ_CODE_AUDIO_PERMISSION
        ));
    }

    public boolean handleRequestPermissionsResult(
            int requestCode,
            @NonNull String[] permissions,
            @NonNull int[] grantResults
    ) {
        if (requestCode != REQ_CODE_AUDIO_PERMISSION) {
            return false;
        }
        MethodChannel.Result res = pendingAudioPermissionResult;
        pendingAudioPermissionResult = null;
        if (res != null) {
            boolean granted = grantResults.length > 0
                    && grantResults[0] == PackageManager.PERMISSION_GRANTED;
            res.success(granted || LocalAudioScanner.hasPermission(appContext));
        }
        return true;
    }

    private void handleScanLocalAudio(MethodCall call, MethodChannel.Result result) {
        Integer limitArg = call.argument("limit");
        int limit = limitArg != null ? limitArg : 500;
        networkExecutor.execute(() -> {
            List<Map<String, Object>> tracks = LocalAudioScanner.scanAudio(appContext, limit);
            Map<String, Object> res = new HashMap<>();
            res.put("tracks", tracks);
            res.put("hasPermission", LocalAudioScanner.hasPermission(appContext));
            mainHandler.post(() -> result.success(res));
        });
    }

    private void handleCacheTrackForOffline(MethodCall call, MethodChannel.Result result) {
        String trackId = strArg(call, "trackId", "");
        String youtubeVideoId = strArg(call, "youtubeVideoId", "");
        String audioUrl = strArg(call, "audioUrl", "");
        String title = strArg(call, "title", "Track");
        String artist = strArg(call, "artist", "Unknown Artist");
        String album = strArg(call, "album", "");
        String artworkUrl = strArg(call, "artworkUrl", "");
        Number durArg = call.argument("durationSec");
        int durationSec = durArg != null ? durArg.intValue() : 180;
        Number playCountArg = call.argument("playCount");
        int playCount = playCountArg != null ? playCountArg.intValue() : 2;
        Number maxMbArg = call.argument("maxCacheMb");
        long maxCacheBytes = maxMbArg != null
                ? Math.max(50L, maxMbArg.longValue()) * 1024L * 1024L
                : OfflineAudioCacheManager.DEFAULT_MAX_CACHE_BYTES;
        Boolean pinnedArg = call.argument("pinned");
        boolean pinned = pinnedArg != null && pinnedArg;

        NativeStreamRegistry.getInstance()
                .getOfflineCacheManager(appContext)
                .enqueueCacheTrack(
                        trackId,
                        youtubeVideoId,
                        audioUrl,
                        title,
                        artist,
                        album,
                        artworkUrl,
                        durationSec,
                        playCount,
                        maxCacheBytes,
                        pinned
                );
        result.success(true);
    }

    private void handleGetOfflineCacheSummary(MethodChannel.Result result) {
        networkExecutor.execute(() -> {
            Map<String, Object> summary = NativeStreamRegistry.getInstance()
                    .getOfflineCacheManager(appContext)
                    .getSummary();
            mainHandler.post(() -> result.success(summary));
        });
    }

    private void handleRemoveCachedTrack(MethodCall call, MethodChannel.Result result) {
        String trackId = strArg(call, "trackId", "");
        boolean removed = NativeStreamRegistry.getInstance()
                .getOfflineCacheManager(appContext)
                .removeTrack(trackId);
        result.success(removed);
    }

    private void handleSetCachedTrackPinned(MethodCall call, MethodChannel.Result result) {
        String trackId = strArg(call, "trackId", "");
        Boolean pinnedArg = call.argument("pinned");
        boolean ok = NativeStreamRegistry.getInstance()
                .getOfflineCacheManager(appContext)
                .setPinned(trackId, pinnedArg != null && pinnedArg);
        result.success(ok);
    }

    private void handleClearOfflineAudioCache(MethodChannel.Result result) {
        networkExecutor.execute(() -> {
            NativeStreamRegistry.getInstance()
                    .getOfflineCacheManager(appContext)
                    .clearAll();
            mainHandler.post(() -> result.success(true));
        });
    }

    @Nullable
    private static OutputStream openTruncatedOutputStream(ContentResolver resolver, Uri uri)
            throws IOException {
        try {
            OutputStream truncated = resolver.openOutputStream(uri, "wt");
            if (truncated != null) return truncated;
        } catch (IllegalArgumentException | UnsupportedOperationException | SecurityException ignored) {
            // Fall back to default write mode if provider rejects "wt"
        }
        return resolver.openOutputStream(uri);
    }

    private String detectCurrentAudioRoute() {
        if (audioManager != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            AudioDeviceInfo[] outputs = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS);
            for (AudioDeviceInfo dev : outputs) {
                int type = dev.getType();
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
                        && (type == AudioDeviceInfo.TYPE_BLE_HEADSET
                                || type == AudioDeviceInfo.TYPE_BLE_SPEAKER)) {
                    return "bluetooth";
                }
                if (type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP
                        || type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO
                        || type == AudioDeviceInfo.TYPE_HEARING_AID) {
                    return "bluetooth";
                }
                if (type == AudioDeviceInfo.TYPE_WIRED_HEADSET
                        || type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES
                        || type == AudioDeviceInfo.TYPE_USB_HEADSET
                        || type == AudioDeviceInfo.TYPE_USB_DEVICE) {
                    return "wired";
                }
            }
        }
        return "speaker";
    }

    private void emitAudioRouteIfChanged() {
        String route = detectCurrentAudioRoute();
        if (!route.equals(lastEmittedAudioRoute)) {
            lastEmittedAudioRoute = route;
            Map<String, Object> payload = new HashMap<>();
            payload.put("type", "audioRoute");
            payload.put("route", route);
            sendEvent(payload);
        }
    }

    public void dispose() {
        disposed = true;
        YouTubeIframeEngine.getInstance(appContext).detachFromActivity(activity);
        NativeStreamRegistry.getInstance().setMediaTransportListener(null);
        if (audioManager != null
                && audioDeviceCallback != null
                && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            audioManager.unregisterAudioDeviceCallback(audioDeviceCallback);
        }
        MethodChannel.Result pendingPerm = pendingAudioPermissionResult;
        pendingAudioPermissionResult = null;
        if (pendingPerm != null) {
            pendingPerm.success(false);
        }
        MethodChannel.Result pending = pendingBackupResult;
        int op = pendingBackupOp;
        pendingBackupResult = null;
        pendingBackupJson = null;
        pendingBackupOp = BACKUP_OP_NONE;
        if (pending != null) {
            if (op == BACKUP_OP_EXPORT) {
                pending.success(false);
            } else {
                pending.success(null);
            }
        }
        mainHandler.removeCallbacks(progressTicker);
        prewarmExecutor.shutdownNow();
        if (mediaController != null) {
            mediaController.removeListener(playerListener);
            mediaController.release();
            mediaController = null;
        }
        if (controllerFuture != null) {
            MediaController.releaseFuture(controllerFuture);
            controllerFuture = null;
        }
        networkExecutor.shutdownNow();
    }

    @Nullable
    private MediaItem buildMediaItemFromMap(@Nullable Map<String, Object> obj) {
        if (obj == null) return null;
        int durationSec = obj.get("durationSec") instanceof Number n ? n.intValue() : 200;
        String source = strVal(obj.get("source"), "youtube");
        boolean explicit = Boolean.TRUE.equals(obj.get("explicit"));
        int popularity = obj.get("popularity") instanceof Number n ? n.intValue() : 78;
        return buildMediaItem(
                strVal(obj.get("trackId"), strVal(obj.get("id"), "")),
                strVal(obj.get("title"), "RiVibe Track"),
                strVal(obj.get("artist"), "RiVibe"),
                strVal(obj.get("album"), "RiVibe"),
                strVal(obj.get("artworkUrl"), ""),
                strVal(obj.get("youtubeVideoId"), ""),
                strVal(obj.get("audioUrl"), ""),
                durationSec,
                source,
                explicit,
                popularity
        );
    }

    @Nullable
    private MediaItem buildMediaItemFromJson(@Nullable JSONObject obj) {
        if (obj == null) return null;
        String vid = obj.optString("youtubeVideoId", "").trim();
        String rawId = obj.optString("id", "").trim();
        String trackId = !vid.isEmpty() ? ("yt-" + vid) : rawId;
        return buildMediaItem(
                trackId,
                obj.optString("title", "RiVibe Track"),
                obj.optString("artist", "YouTube Music"),
                obj.optString("album", "YouTube Music"),
                obj.optString("artworkUrl", ""),
                vid,
                obj.optString("audioUrl", ""),
                obj.optInt("durationSec", 200),
                obj.optString("source", "youtube"),
                obj.optBoolean("explicit", false),
                obj.optInt("popularity", 78)
        );
    }

    private MediaItem buildMediaItem(
            String trackId,
            String title,
            String artist,
            String album,
            String artworkUrl,
            String youtubeVideoId,
            String audioUrl
    ) {
        return buildMediaItem(
                trackId,
                title,
                artist,
                album,
                artworkUrl,
                youtubeVideoId,
                audioUrl,
                200,
                "youtube",
                false,
                78
        );
    }

    private MediaItem buildMediaItem(
            String trackId,
            String title,
            String artist,
            String album,
            String artworkUrl,
            String youtubeVideoId,
            String audioUrl,
            int durationSec,
            String source,
            boolean explicit,
            int popularity
    ) {
        String cleanVid = youtubeVideoId != null ? youtubeVideoId.replace("yt-", "").trim() : "";
        String cleanAudioUrl = audioUrl != null ? audioUrl.trim() : "";
        if (cleanVid.isEmpty() && cleanAudioUrl.isEmpty()) {
            return null;
        }

        File cachedFile = NativeStreamRegistry.getInstance()
                .getOfflineCacheManager(appContext)
                .findCachedFileForKey(trackId, cleanVid);
        boolean hasDirectLocalUri = !cleanAudioUrl.isEmpty()
                && (cleanAudioUrl.startsWith("content://")
                        || cleanAudioUrl.startsWith("file://")
                        || cleanAudioUrl.startsWith("/"));
        Uri mediaUri;
        if (hasDirectLocalUri && (cleanVid.isEmpty() || "local".equalsIgnoreCase(source))) {
            mediaUri = cleanAudioUrl.startsWith("/")
                    ? Uri.fromFile(new File(cleanAudioUrl))
                    : Uri.parse(cleanAudioUrl);
        } else if (cachedFile != null && cachedFile.exists() && cachedFile.length() > 0) {
            mediaUri = Uri.fromFile(cachedFile);
        } else if (!cleanVid.isEmpty()) {
            mediaUri = Uri.parse(RiVibePlaybackService.NATIVE_TRACK_SCHEME + "://yt/" + cleanVid);
        } else {
            mediaUri = cleanAudioUrl.startsWith("/")
                    ? Uri.fromFile(new File(cleanAudioUrl))
                    : Uri.parse(cleanAudioUrl);
        }

        String safeTitle = title != null && !title.isEmpty() ? title : "RiVibe Track";
        String safeArtist = artist != null && !artist.isEmpty() ? artist : "RiVibe";
        String safeAlbum = album != null && !album.isEmpty() ? album : "RiVibe";
        String safeArtwork = artworkUrl != null ? InnertubeJsonParser.toHighResThumbnail(artworkUrl.trim()) : "";
        if (safeArtwork.isEmpty() && !cleanVid.isEmpty()) {
            safeArtwork = "https://i.ytimg.com/vi/" + cleanVid + "/hqdefault.jpg";
        }
        String resolvedId = (trackId != null && !trackId.isEmpty())
                ? trackId
                : (!cleanVid.isEmpty() ? "yt-" + cleanVid : cleanAudioUrl);

        String resolvedSource = (source == null || source.isEmpty())
                ? (cleanVid.isEmpty() ? "local" : "youtube")
                : source;
        int resolvedDuration = durationSec > 0 ? durationSec : 200;
        int resolvedPopularity = Math.max(1, Math.min(100, popularity));

        Bundle extras = new Bundle();
        extras.putString("id", resolvedId);
        extras.putString("title", safeTitle);
        extras.putString("artist", safeArtist);
        extras.putString("album", safeAlbum);
        extras.putString("artworkUrl", safeArtwork);
        extras.putString("youtubeVideoId", cleanVid);
        extras.putString("audioUrl", cleanAudioUrl);
        extras.putInt("durationSec", resolvedDuration);
        extras.putString("source", resolvedSource);
        extras.putBoolean("explicit", explicit);
        extras.putInt("popularity", resolvedPopularity);

        Map<String, Object> cachedTrack = new HashMap<>();
        cachedTrack.put("id", resolvedId);
        cachedTrack.put("title", safeTitle);
        cachedTrack.put("artist", safeArtist);
        cachedTrack.put("album", safeAlbum);
        cachedTrack.put("artworkUrl", safeArtwork);
        cachedTrack.put("youtubeVideoId", cleanVid);
        cachedTrack.put("audioUrl", cleanAudioUrl);
        cachedTrack.put("durationSec", resolvedDuration);
        cachedTrack.put("source", resolvedSource);
        cachedTrack.put("explicit", explicit);
        cachedTrack.put("popularity", resolvedPopularity);
        knownTrackMaps.put(resolvedId, Collections.unmodifiableMap(cachedTrack));

        MediaMetadata.Builder metadataBuilder = new MediaMetadata.Builder()
                .setTitle(safeTitle)
                .setArtist(safeArtist)
                .setAlbumTitle(safeAlbum)
                .setExtras(extras);
        if (!safeArtwork.isEmpty()) {
            metadataBuilder.setArtworkUri(Uri.parse(safeArtwork));
        }

        MediaItem.Builder itemBuilder = new MediaItem.Builder()
                .setMediaId(resolvedId)
                .setUri(mediaUri)
                .setMediaMetadata(metadataBuilder.build());
        if (!cleanVid.isEmpty()) {
            itemBuilder.setCustomCacheKey(cleanVid);
        }
        return itemBuilder.build();
    }

    private Map<String, Object> mediaItemToTrackMap(MediaItem item) {
        Map<String, Object> map = new HashMap<>();
        MediaMetadata meta = item.mediaMetadata;
        Bundle extras = meta.extras;

        String vid = extras != null ? extras.getString("youtubeVideoId", "") : "";
        if (vid.isEmpty()) {
            vid = extractVideoIdFromMediaItem(item);
        }
        String id = extras != null ? extras.getString("id", item.mediaId) : item.mediaId;
        if (id == null || id.isEmpty()) {
            id = !vid.isEmpty() ? "yt-" + vid : "";
        }
        Map<String, Object> cached = !id.isEmpty() ? knownTrackMaps.get(id) : null;

        if (vid.isEmpty() && cached != null) {
            Object cachedVid = cached.get("youtubeVideoId");
            if (cachedVid instanceof String) vid = (String) cachedVid;
        }
        String title = extras != null ? extras.getString("title", "") : "";
        if (title.isEmpty() && meta.title != null) title = meta.title.toString();
        if (title.isEmpty() && cached != null) {
            Object cachedTitle = cached.get("title");
            if (cachedTitle instanceof String) title = (String) cachedTitle;
        }
        String artist = extras != null ? extras.getString("artist", "") : "";
        if (artist.isEmpty() && meta.artist != null) artist = meta.artist.toString();
        if (artist.isEmpty() && cached != null) {
            Object cachedArtist = cached.get("artist");
            if (cachedArtist instanceof String) artist = (String) cachedArtist;
        }
        String album = extras != null ? extras.getString("album", "") : "";
        if (album.isEmpty() && meta.albumTitle != null) album = meta.albumTitle.toString();
        if (album.isEmpty() && cached != null) {
            Object cachedAlbum = cached.get("album");
            if (cachedAlbum instanceof String) album = (String) cachedAlbum;
        }
        String artwork = extras != null ? extras.getString("artworkUrl", "") : "";
        if (artwork.isEmpty() && meta.artworkUri != null) artwork = meta.artworkUri.toString();
        if (artwork.isEmpty() && cached != null) {
            Object cachedArtwork = cached.get("artworkUrl");
            if (cachedArtwork instanceof String) artwork = (String) cachedArtwork;
        }
        String audioUrl = extras != null ? extras.getString("audioUrl", "") : "";
        if (audioUrl.isEmpty() && cached != null) {
            Object cachedAudio = cached.get("audioUrl");
            if (cachedAudio instanceof String) audioUrl = (String) cachedAudio;
        }
        if (audioUrl.isEmpty() && item.localConfiguration != null && item.localConfiguration.uri != null) {
            String scheme = item.localConfiguration.uri.getScheme();
            if (!RiVibePlaybackService.NATIVE_TRACK_SCHEME.equals(scheme)) {
                audioUrl = item.localConfiguration.uri.toString();
            }
        }
        int durationSec = extras != null
                ? extras.getInt("durationSec", cached != null && cached.get("durationSec") instanceof Number ? ((Number) cached.get("durationSec")).intValue() : 200)
                : (cached != null && cached.get("durationSec") instanceof Number ? ((Number) cached.get("durationSec")).intValue() : 200);
        String source = extras != null
                ? extras.getString("source", cached != null && cached.get("source") instanceof String ? (String) cached.get("source") : (vid.isEmpty() ? "local" : "youtube"))
                : (cached != null && cached.get("source") instanceof String ? (String) cached.get("source") : (vid.isEmpty() ? "local" : "youtube"));
        boolean explicit = extras != null
                ? extras.getBoolean("explicit", cached != null && Boolean.TRUE.equals(cached.get("explicit")))
                : (cached != null && Boolean.TRUE.equals(cached.get("explicit")));
        int popularity = extras != null
                ? extras.getInt("popularity", cached != null && cached.get("popularity") instanceof Number ? ((Number) cached.get("popularity")).intValue() : 78)
                : (cached != null && cached.get("popularity") instanceof Number ? ((Number) cached.get("popularity")).intValue() : 78);

        map.put("id", id);
        map.put("title", title.isEmpty() ? "Untitled" : title);
        map.put("artist", artist.isEmpty() ? "YouTube Music" : artist);
        map.put("album", album.isEmpty() ? "YouTube Music" : album);
        map.put("artworkUrl", artwork);
        map.put("youtubeVideoId", vid);
        map.put("audioUrl", audioUrl);
        map.put("durationSec", durationSec);
        map.put("source", source);
        map.put("explicit", explicit);
        map.put("popularity", popularity);
        return map;
    }

    private String extractVideoIdFromMediaItem(MediaItem item) {
        if (item == null || item.localConfiguration == null) return "";
        if (item.localConfiguration.customCacheKey != null
                && !item.localConfiguration.customCacheKey.isEmpty()) {
            return item.localConfiguration.customCacheKey;
        }
        Uri uri = item.localConfiguration.uri;
        if (uri != null && RiVibePlaybackService.NATIVE_TRACK_SCHEME.equals(uri.getScheme())) {
            String seg = uri.getLastPathSegment();
            return seg != null ? seg : "";
        }
        return "";
    }

    private void prewarmVideoStream(String videoId) {
        String clean = videoId != null ? videoId.replace("yt-", "").trim() : "";
        if (clean.isEmpty() || disposed || prewarmExecutor.isShutdown()) return;
        NativeStreamRegistry registry = NativeStreamRegistry.getInstance();
        String quality = registry.getAudioConfig().audioQuality;
        try {
            prewarmExecutor.execute(() -> {
                if (!disposed) {
                    registry.prewarmStreamHead(appContext, clean, quality);
                }
            });
        } catch (java.util.concurrent.RejectedExecutionException ignored) {}
    }

    private void prewarmUpcomingControllerItem(MediaController controller) {
        int count = controller.getMediaItemCount();
        if (count <= 1) return;
        int nextIdx = controller.getNextMediaItemIndex();
        if (nextIdx == C.INDEX_UNSET) {
            nextIdx = controller.getCurrentMediaItemIndex() + 1;
        }
        for (int offset = 0; offset < 2; offset++) {
            int idx = nextIdx + offset;
            if (idx >= 0 && idx < count) {
                prewarmVideoStream(extractVideoIdFromMediaItem(controller.getMediaItemAt(idx)));
            }
        }
    }

    private interface ControllerAction {
        void run(MediaController controller);
    }

    private void withController(MethodChannel.Result result, ControllerAction action) {
        mainHandler.post(() -> {
            if (disposed) {
                result.error("DISPOSED", "Audio bridge disposed", null);
                return;
            }
            if (mediaController != null) {
                if (mediaController.isConnected()) {
                    action.run(mediaController);
                    return;
                }
                mediaController.removeListener(playerListener);
                mediaController.release();
                mediaController = null;
                if (controllerFuture != null) {
                    MediaController.releaseFuture(controllerFuture);
                    controllerFuture = null;
                }
            }

            if (controllerFuture == null) {
                SessionToken token = new SessionToken(
                        appContext,
                        new ComponentName(appContext, RiVibePlaybackService.class)
                );
                controllerFuture = new MediaController.Builder(appContext, token).buildAsync();
            }

            ListenableFuture<MediaController> future = controllerFuture;
            future.addListener(() -> {
                if (controllerFuture == future) {
                    controllerFuture = null;
                }
                if (disposed) {
                    try {
                        MediaController connected = future.get();
                        connected.release();
                    } catch (Exception ignored) {}
                    return;
                }
                try {
                    MediaController connected = future.get();
                    if (!connected.isConnected()) {
                        connected.release();
                        result.error(
                                "SERVICE_ERROR",
                                "RiVibe playback service disconnected",
                                null
                        );
                        return;
                    }
                    if (mediaController != connected) {
                        if (mediaController != null) {
                            mediaController.removeListener(playerListener);
                            mediaController.release();
                        }
                        mediaController = connected;
                        mediaController.addListener(playerListener);
                    }
                    action.run(connected);
                } catch (Exception ex) {
                    result.error(
                            "SERVICE_ERROR",
                            "Could not connect to RiVibe playback service",
                            ex.getMessage()
                    );
                }
            }, ContextCompat.getMainExecutor(appContext));
        });
    }

    private void startProgressTicker() {
        mainHandler.removeCallbacks(progressTicker);
        if (!disposed) {
            mainHandler.postDelayed(progressTicker, PROGRESS_INTERVAL_MS);
        }
    }

    private void emitPlaybackState(MediaController controller) {
        Map<String, Object> map = buildSnapshotMap(controller);
        map.put("type", "playbackState");
        sendEvent(map);
    }

    private void emitQueueSnapshot(
            MediaController controller,
            String previousTrackId,
            boolean autoTransition
    ) {
        sendEvent(buildQueueSnapshotMap(controller, previousTrackId, autoTransition));
    }

    private Map<String, Object> buildQueueSnapshotMap(
            MediaController controller,
            String previousTrackId,
            boolean autoTransition
    ) {
        Map<String, Object> map = buildSnapshotMap(controller);
        map.put("type", "queueSnapshot");
        int count = controller.getMediaItemCount();
        int currIdx = count > 0
                ? Math.max(0, Math.min(controller.getCurrentMediaItemIndex(), count - 1))
                : 0;
        List<Map<String, Object>> items = new ArrayList<>(count);
        for (int i = 0; i < count; i++) {
            items.add(mediaItemToTrackMap(controller.getMediaItemAt(i)));
        }
        map.put("items", items);
        map.put("queueIndex", currIdx);
        map.put("repeatMode", repeatModeToString(controller.getRepeatMode()));
        map.put("shuffle", shuffleEnabled);
        map.put("autoplayIds", new ArrayList<>(autoplayTrackIds));
        map.put("previousTrackId", previousTrackId != null ? previousTrackId : "");
        map.put("autoTransition", autoTransition);
        if (count > 0 && currIdx < count) {
            MediaItem currentItem = controller.getMediaItemAt(currIdx);
            if (currentItem.mediaId != null && !currentItem.mediaId.isEmpty()) {
                map.put("trackId", currentItem.mediaId);
            }
        }
        return map;
    }

    private static String repeatModeToString(int repeatMode) {
        return switch (repeatMode) {
            case Player.REPEAT_MODE_ONE -> "one";
            case Player.REPEAT_MODE_ALL -> "all";
            default -> "off";
        };
    }

    private Map<String, Object> buildSnapshotMap(MediaController controller) {
        long posMs = Math.max(0L, controller.getCurrentPosition());
        long rawDurMs = controller.getDuration();
        double durSec = currentIsLiveStream || rawDurMs == C.TIME_UNSET || rawDurMs <= 0L
                ? 0.0
                : rawDurMs / 1000.0;

        boolean inSwitchGrace = System.currentTimeMillis() < switchGraceUntilMs
                && controller.getPlaybackState() != Player.STATE_ENDED;
        boolean effectivePlaying = controller.isPlaying()
                || (controller.getPlayWhenReady()
                        && (controller.getPlaybackState() == Player.STATE_BUFFERING || inSwitchGrace));

        MediaItem currItem = controller.getMediaItemCount() > 0 ? controller.getCurrentMediaItem() : null;
        String resolvedTrackId = (currItem != null && currItem.mediaId != null && !currItem.mediaId.isEmpty())
                ? currItem.mediaId
                : activeTrackId;

        if (pendingSeekTargetMs >= 0L) {
            if (!resolvedTrackId.equals(pendingSeekTrackId)
                    || System.currentTimeMillis() >= pendingSeekUntilMs
                    || Math.abs(posMs - pendingSeekTargetMs) <= 1500L) {
                pendingSeekTargetMs = -1L;
                pendingSeekUntilMs = 0L;
                pendingSeekTrackId = "";
            } else {
                posMs = pendingSeekTargetMs;
            }
        }

        Map<String, Object> snapshot = new HashMap<>();
        snapshot.put("trackId", resolvedTrackId);
        snapshot.put("isPlaying", effectivePlaying);
        snapshot.put("currentTime", posMs / 1000.0);
        snapshot.put("duration", durSec);
        snapshot.put("isBuffering", controller.getPlaybackState() == Player.STATE_BUFFERING);
        return snapshot;
    }

    private void handleDownloadAndInstallApk(MethodCall call, MethodChannel.Result result) {
        String downloadUrl = strArg(call, "downloadUrl", "").trim();
        if (downloadUrl.isEmpty()) {
            result.error("INVALID_URL", "Missing APK download URL", null);
            return;
        }
        networkExecutor.execute(() -> {
            try {
                String status = AppUpdateHelper.downloadAndInstallApk(
                        appContext,
                        activity,
                        downloadUrl
                );
                mainHandler.post(() -> result.success(status));
            } catch (Exception ex) {
                mainHandler.post(() -> result.error(
                        "UPDATE_ERROR",
                        ex.getMessage() != null ? ex.getMessage() : "APK update failed",
                        null
                ));
            }
        });
    }

    private void handleShareImageFile(MethodCall call, MethodChannel.Result result) {
        String filePath = strArg(call, "filePath", "").trim();
        String text = strArg(call, "text", "").trim();
        if (filePath.isEmpty()) {
            result.success(false);
            return;
        }
        try {
            File target = new File(filePath).getCanonicalFile();
            File cacheRoot = appContext.getCacheDir().getCanonicalFile();
            String rootPrefix = cacheRoot.getPath() + File.separator;
            if (!target.exists() || !target.isFile() || !target.getPath().startsWith(rootPrefix)) {
                result.success(false);
                return;
            }
            Uri contentUri = FileProvider.getUriForFile(
                    appContext,
                    appContext.getPackageName() + ".fileprovider",
                    target
            );
            Intent share = new Intent(Intent.ACTION_SEND);
            share.setType("image/png");
            share.putExtra(Intent.EXTRA_STREAM, contentUri);
            if (!text.isEmpty()) {
                share.putExtra(Intent.EXTRA_TEXT, text);
            }
            share.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            Intent chooser = Intent.createChooser(share, "Share Lyric Card");
            chooser.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            if (activity != null) {
                activity.startActivity(chooser);
            } else {
                chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                appContext.startActivity(chooser);
            }
            result.success(true);
        } catch (Exception ex) {
            result.success(false);
        }
    }

    private static List<Map<String, Object>> jsonArrayToList(JSONArray array) {
        List<Map<String, Object>> out = new ArrayList<>();
        if (array == null) return out;
        for (int i = 0; i < array.length(); i++) {
            JSONObject obj = array.optJSONObject(i);
            if (obj == null) continue;
            try {
                out.add(jsonObjectToMap(obj));
            } catch (JSONException ignored) {}
        }
        return out;
    }

    private static Map<String, Object> jsonObjectToMap(JSONObject obj) throws JSONException {
        Map<String, Object> map = new HashMap<>();
        var keys = obj.keys();
        while (keys.hasNext()) {
            String key = keys.next();
            Object val = obj.get(key);
            if (val instanceof JSONObject nestedObj) {
                val = jsonObjectToMap(nestedObj);
            } else if (val instanceof JSONArray nestedArr) {
                List<Object> list = new ArrayList<>();
                for (int i = 0; i < nestedArr.length(); i++) {
                    Object item = nestedArr.get(i);
                    list.add(item instanceof JSONObject nested ? jsonObjectToMap(nested) : item);
                }
                val = list;
            } else if (val == JSONObject.NULL) {
                val = null;
            }
            map.put(key, val);
        }
        return map;
    }

    private static String strArg(MethodCall call, String key, String fallback) {
        Object val = call.argument(key);
        return val != null ? val.toString() : fallback;
    }

    private static int intArg(MethodCall call, String key, int fallback) {
        Object val = call.argument(key);
        if (val instanceof Number n) return n.intValue();
        return fallback;
    }

    private static boolean boolArg(MethodCall call, String key, boolean fallback) {
        Object val = call.argument(key);
        if (val instanceof Boolean b) return b;
        return fallback;
    }

    private static double doubleArg(MethodCall call, String key, double fallback) {
        Object val = call.argument(key);
        if (val instanceof Number n) return n.doubleValue();
        return fallback;
    }

    private static String strVal(Object val, String fallback) {
        return val != null ? val.toString() : fallback;
    }

    private static String extractReadableError(PlaybackException error) {
        Throwable cur = error.getCause();
        while (cur != null) {
            if (cur.getMessage() != null && !cur.getMessage().isEmpty()) {
                return cur.getMessage();
            }
            cur = cur.getCause();
        }
        return error.getMessage() != null ? error.getMessage() : "Audio playback failed";
    }
}
