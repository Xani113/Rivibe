package com.rivibe.app.nativeaudio;

import android.app.Activity;
import android.content.ComponentName;
import android.content.Context;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.core.content.ContextCompat;
import androidx.media3.common.C;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MediaMetadata;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.Player;
import androidx.media3.session.MediaController;
import androidx.media3.session.SessionToken;
import com.google.common.util.concurrent.ListenableFuture;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.EventChannel;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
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

    private volatile String activeTrackId = "";
    private volatile String activeVideoId = "";
    private volatile boolean currentIsLiveStream = false;
    private volatile float currentVolume = 0.85f;
    private volatile boolean currentMuted = false;
    private volatile long switchGraceUntilMs = 0L;
    private boolean tickerRunning = false;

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
            tickerRunning = false;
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
                tickerRunning = false;
                Map<String, Object> ended = new HashMap<>();
                ended.put("type", "playbackEnded");
                ended.put("trackId", activeTrackId);
                sendEvent(ended);
            }
        }

        @Override
        public void onPlayerError(@NonNull PlaybackException error) {
            tickerRunning = false;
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
            case "getCapabilities" -> handleGetCapabilities(result);
            case "searchCatalog" -> handleSearchCatalog(call, result);
            case "getRecommendations" -> handleGetRecommendations(call, result);
            case "resolveStream" -> handleResolveStream(call, result);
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
            default -> result.notImplemented();
        }
    }

    private void handleGetCapabilities(MethodChannel.Result result) {
        Map<String, Object> res = new HashMap<>();
        res.put("nativeAvailable", true);
        res.put("engine", "media3-exoplayer+innertube");
        res.put("innertube", true);
        res.put("media3", true);
        result.success(res);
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

    private void handleResolveStream(MethodCall call, MethodChannel.Result result) {
        String videoId = strArg(call, "videoId", "");
        String quality = strArg(call, "quality", "HIGHEST");
        if (videoId.isEmpty()) {
            result.error("INVALID_ARGS", "videoId is required", null);
            return;
        }

        networkExecutor.execute(() -> {
            try {
                InnertubeMusicClient.ResolvedStream resolved = NativeStreamRegistry.getInstance()
                        .getInnertubeClient()
                        .resolveAudioStream(videoId, quality);
                Map<String, Object> res = new HashMap<>();
                res.put("streamUrl", resolved.streamUrl);
                res.put("mimeType", resolved.mimeType);
                res.put("bitrate", resolved.bitrate);
                res.put("durationSec", resolved.durationSec);
                res.put("clientName", resolved.clientName);
                res.put("expiresAtMs", resolved.expiresAtMs);
                mainHandler.post(() -> result.success(res));
            } catch (Exception ex) {
                mainHandler.post(() -> result.error(
                        "STREAM_ERROR",
                        ex.getMessage() != null ? ex.getMessage() : "Stream resolution failed",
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

        activeTrackId = mediaItem.mediaId;
        activeVideoId = cleanVid;
        currentIsLiveStream = isLive;

        switchGraceUntilMs = System.currentTimeMillis() + 3500L;
        withController(result, controller -> {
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
            if (!anchorTrackId.isEmpty() && !anchorTrackId.equals(activeTrackId)) {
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
        withController(result, controller -> {
            tickerRunning = false;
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

    public void dispose() {
        NativeStreamRegistry.getInstance().setMediaTransportListener(null);
        tickerRunning = false;
        mainHandler.removeCallbacks(progressTicker);
        if (mediaController != null) {
            mediaController.removeListener(playerListener);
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

        Uri mediaUri = !cleanVid.isEmpty()
                ? Uri.parse(RiVibePlaybackService.NATIVE_TRACK_SCHEME + "://yt/" + cleanVid)
                : Uri.parse(cleanAudioUrl);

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
        InnertubeMusicClient client = NativeStreamRegistry.getInstance().getInnertubeClient();
        if (client.getCachedStream(clean) != null) return;
        networkExecutor.execute(() -> {
            try {
                client.resolveAudioStream(clean, "HIGHEST");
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
            if (mediaController != null && mediaController.isConnected()) {
                action.run(mediaController);
                return;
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
                try {
                    MediaController connected = future.get();
                    if (mediaController != connected) {
                        if (mediaController != null) {
                            mediaController.removeListener(playerListener);
                        }
                        mediaController = connected;
                        mediaController.addListener(playerListener);
                    }
                    action.run(connected);
                } catch (Exception ex) {
                    controllerFuture = null;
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
        tickerRunning = true;
        mainHandler.postDelayed(progressTicker, PROGRESS_INTERVAL_MS);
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
