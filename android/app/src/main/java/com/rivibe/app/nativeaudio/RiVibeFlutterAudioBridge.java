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
import java.util.HashMap;
import java.util.List;
import java.util.Map;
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
    private volatile boolean disposed = false;
    private volatile String lastEmittedAudioRoute = "";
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
            if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO) {
                String prevTrackId = activeTrackId;
                activeTrackId = mediaItem.mediaId;
                activeVideoId = extractVideoIdFromMediaItem(mediaItem);
                currentIsLiveStream = false;
                switchGraceUntilMs = System.currentTimeMillis() + 3500L;
                prewarmUpcomingControllerItem(controller);
                startProgressTicker();
                emitPlaybackState(controller);

                Map<String, Object> payload = new HashMap<>();
                payload.put("type", "trackAutoAdvanced");
                payload.put("previousTrackId", prevTrackId);
                payload.put("trackId", activeTrackId);
                sendEvent(payload);
            }
        }

        @Override
        public void onPlaybackStateChanged(int playbackState) {
            MediaController controller = mediaController;
            if (controller == null) return;
            emitPlaybackState(controller);
            if (playbackState == Player.STATE_BUFFERING || controller.isPlaying()) {
                startProgressTicker();
            } else if (playbackState == Player.STATE_ENDED) {
                Map<String, Object> ended = new HashMap<>();
                ended.put("type", "playbackEnded");
                ended.put("trackId", activeTrackId);
                sendEvent(ended);
            }
        }

        @Override
        public void onPlayerError(@NonNull PlaybackException error) {
            String vid = activeVideoId;
            if (vid != null && !vid.isEmpty()) {
                NativeStreamRegistry.getInstance().getInnertubeClient().invalidateStream(vid);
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
                JSONArray tracks = NativeStreamRegistry.getInstance()
                        .getInnertubeClient()
                        .searchSongs(query, limit);
                Map<String, Object> res = new HashMap<>();
                res.put("tracks", jsonArrayToList(tracks));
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
            switchGraceUntilMs = System.currentTimeMillis() + 3500L;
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
            AudioQualityConfig.AudioEngineConfig cfg =
                    NativeStreamRegistry.getInstance().getAudioConfig();
            boolean allowUpcoming = cfg.crossfadeSec > 0 || cfg.gapless;
            int count = controller.getMediaItemCount();
            if (count > 0) {
                int currentIdx = Math.max(0, controller.getCurrentMediaItemIndex());
                if (count > currentIdx + 1) {
                    controller.removeMediaItems(currentIdx + 1, count);
                }
                if (allowUpcoming && !upcomingItems.isEmpty()) {
                    controller.addMediaItems(upcomingItems);
                }
            }
            result.success(null);
        });
    }

    private void handleSetRepeatMode(MethodCall call, MethodChannel.Result result) {
        String mode = strArg(call, "mode", "off");
        int repeatInt = "one".equals(mode) ? Player.REPEAT_MODE_ONE : Player.REPEAT_MODE_OFF;
        withController(result, controller -> {
            controller.setRepeatMode(repeatInt);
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
        switchGraceUntilMs = System.currentTimeMillis() + 2000L;
        withController(result, controller -> {
            controller.setPlayWhenReady(true);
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
            controller.stop();
            controller.clearMediaItems();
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
                reverbPreset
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
        result.success(null);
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

    private MediaItem buildMediaItem(
            String trackId,
            String title,
            String artist,
            String album,
            String artworkUrl,
            String youtubeVideoId,
            String audioUrl
    ) {
        String cleanVid = youtubeVideoId != null ? youtubeVideoId.replace("yt-", "").trim() : "";
        String cleanAudioUrl = audioUrl != null ? audioUrl.trim() : "";
        if (cleanVid.isEmpty() && cleanAudioUrl.isEmpty()) {
            return null;
        }

        File cachedFile = NativeStreamRegistry.getInstance()
                .getOfflineCacheManager(appContext)
                .findCachedFileForKey(trackId, cleanVid);
        Uri mediaUri = (cachedFile != null && cachedFile.exists() && cachedFile.length() > 0)
                ? Uri.fromFile(cachedFile)
                : (!cleanVid.isEmpty()
                        ? Uri.parse(RiVibePlaybackService.NATIVE_TRACK_SCHEME + "://yt/" + cleanVid)
                        : Uri.parse(cleanAudioUrl));

        MediaMetadata.Builder metadataBuilder = new MediaMetadata.Builder()
                .setTitle(title != null && !title.isEmpty() ? title : "RiVibe Track")
                .setArtist(artist != null && !artist.isEmpty() ? artist : "RiVibe")
                .setAlbumTitle(album != null && !album.isEmpty() ? album : "RiVibe");
        if (artworkUrl != null && !artworkUrl.isEmpty()) {
            metadataBuilder.setArtworkUri(Uri.parse(artworkUrl));
        }

        String resolvedId = (trackId != null && !trackId.isEmpty()) ? trackId : cleanVid;
        MediaItem.Builder itemBuilder = new MediaItem.Builder()
                .setMediaId(resolvedId)
                .setUri(mediaUri)
                .setMediaMetadata(metadataBuilder.build());
        if (!cleanVid.isEmpty()) {
            itemBuilder.setCustomCacheKey(cleanVid);
        }
        return itemBuilder.build();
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
        if (clean.isEmpty()) return;
        String quality = NativeStreamRegistry.getInstance().getAudioConfig().audioQuality;
        InnertubeMusicClient client = NativeStreamRegistry.getInstance().getInnertubeClient();
        if (client.getCachedStream(clean, quality) != null) return;
        networkExecutor.execute(() -> {
            try {
                client.resolveAudioStream(clean, quality);
            } catch (Exception ignored) {
                // Best-effort prefetch
            }
        });
    }

    private void prewarmUpcomingControllerItem(MediaController controller) {
        int nextIdx = controller.getCurrentMediaItemIndex() + 1;
        if (nextIdx >= 0 && nextIdx < controller.getMediaItemCount()) {
            prewarmVideoStream(extractVideoIdFromMediaItem(controller.getMediaItemAt(nextIdx)));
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

        Map<String, Object> snapshot = new HashMap<>();
        snapshot.put("trackId", activeTrackId);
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
