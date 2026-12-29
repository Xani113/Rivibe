package com.rivibe.app.nativeaudio;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.media.AudioAttributes;
import android.media.AudioFocusRequest;
import android.media.AudioManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Looper;
import android.os.SystemClock;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.core.content.ContextCompat;
import androidx.media3.common.C;
import androidx.media3.common.MediaItem;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.PlaybackParameters;
import androidx.media3.common.Player;
import androidx.media3.common.SimpleBasePlayer;
import androidx.media3.common.util.UnstableApi;
import com.google.common.util.concurrent.Futures;
import com.google.common.util.concurrent.ListenableFuture;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/**
 * Media3 {@link SimpleBasePlayer} adapter backed by {@link YouTubeIframeEngine}.
 * Keeps queue state, progress bar sync, audio focus, becoming-noisy pauses,
 * and lock-screen MediaSession controls synchronized whenever ExoPlayer falls back
 * to the official YouTube IFrame Player API.
 */
@OptIn(markerClass = UnstableApi.class)
final class IframeMedia3Player extends SimpleBasePlayer implements YouTubeIframeEngine.Listener {

    interface HostCallbacks {
        void onFallbackPlayingStateChanged(boolean activelyPlaying);

        void onSwitchToExoPlayerRequested(
                @NonNull List<MediaItem> queueItems,
                int targetIndex,
                long positionMs,
                boolean playWhenReady,
                int repeatMode,
                float volume,
                boolean autoTransition
        );
    }

    private static final Commands AVAILABLE_COMMANDS = new Commands.Builder()
            .addAll(
                    COMMAND_PLAY_PAUSE,
                    COMMAND_PREPARE,
                    COMMAND_STOP,
                    COMMAND_SEEK_TO_DEFAULT_POSITION,
                    COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM,
                    COMMAND_SEEK_TO_MEDIA_ITEM,
                    COMMAND_SEEK_TO_NEXT,
                    COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
                    COMMAND_SEEK_TO_PREVIOUS,
                    COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
                    COMMAND_SET_SPEED_AND_PITCH,
                    COMMAND_SET_REPEAT_MODE,
                    COMMAND_GET_CURRENT_MEDIA_ITEM,
                    COMMAND_GET_TIMELINE,
                    COMMAND_GET_METADATA,
                    COMMAND_SET_MEDIA_ITEM,
                    COMMAND_CHANGE_MEDIA_ITEMS,
                    COMMAND_GET_VOLUME,
                    COMMAND_SET_VOLUME
            )
            .build();

    private final Context appContext;
    private final YouTubeIframeEngine iframeEngine;
    private final HostCallbacks hostCallbacks;
    @Nullable
    private final AudioManager audioManager;

    private final List<MediaItem> playlist = new ArrayList<>();
    private int currentIndex = C.INDEX_UNSET;
    private int repeatMode = REPEAT_MODE_OFF;
    private int playbackState = STATE_IDLE;
    private boolean playWhenReady = false;
    private boolean isLoading = false;
    private float targetVolume = 1.0f;
    private boolean duckedByFocus = false;
    private long positionMs = 0L;
    private long durationMs = C.TIME_UNSET;
    private long bufferedPositionMs = 0L;
    private long pendingSeekTargetMs = C.TIME_UNSET;
    private long pendingSeekUntilMs = 0L;
    private PlaybackParameters playbackParameters = PlaybackParameters.DEFAULT;
    @Nullable
    private PlaybackException playerError = null;
    private androidx.media3.common.AudioAttributes media3AudioAttributes =
            androidx.media3.common.AudioAttributes.DEFAULT;

    private boolean active = false;
    private boolean receiversRegistered = false;
    private boolean reachedPlayingForCurrentItem = false;
    private boolean retriedInitialPause = false;
    private long sessionGeneration = 0L;
    @Nullable
    private AudioFocusRequest focusRequest = null;

    private final AudioManager.OnAudioFocusChangeListener focusChangeListener;

    private final BroadcastReceiver noisyReceiver = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            if (active && AudioManager.ACTION_AUDIO_BECOMING_NOISY.equals(intent != null ? intent.getAction() : null)) {
                playWhenReady = false;
                iframeEngine.pause();
                hostCallbacks.onFallbackPlayingStateChanged(false);
                invalidateState();
            }
        }
    };

    IframeMedia3Player(
            @NonNull Context context,
            @NonNull Looper looper,
            @NonNull YouTubeIframeEngine iframeEngine,
            @NonNull HostCallbacks callbacks
    ) {
        super(looper);
        this.appContext = context.getApplicationContext();
        this.iframeEngine = iframeEngine;
        this.hostCallbacks = callbacks;
        this.audioManager = (AudioManager) appContext.getSystemService(Context.AUDIO_SERVICE);
        this.focusChangeListener = this::handleAudioFocusChange;
        this.iframeEngine.addListener(this);
    }

    private void handleAudioFocusChange(int focusChange) {
        if (!active) return;
        switch (focusChange) {
            case AudioManager.AUDIOFOCUS_LOSS -> {
                duckedByFocus = false;
                if (playWhenReady) {
                    playWhenReady = false;
                    iframeEngine.pause();
                    hostCallbacks.onFallbackPlayingStateChanged(false);
                    invalidateState();
                }
                abandonFocus();
            }
            case AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                duckedByFocus = false;
                if (playWhenReady) {
                    iframeEngine.pause();
                    hostCallbacks.onFallbackPlayingStateChanged(false);
                }
            }
            case AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                duckedByFocus = true;
                iframeEngine.setVolume(Math.min(targetVolume, 0.25f));
            }
            case AudioManager.AUDIOFOCUS_GAIN -> {
                duckedByFocus = false;
                iframeEngine.setVolume(targetVolume);
                if (playWhenReady && active) {
                    iframeEngine.play();
                    hostCallbacks.onFallbackPlayingStateChanged(true);
                }
            }
        }
    }

    void activateAndPlay(
            @NonNull List<MediaItem> items,
            int startIndex,
            long startPosMs,
            boolean shouldPlay,
            int repeatMode,
            float volume,
            @NonNull PlaybackParameters params,
            @NonNull androidx.media3.common.AudioAttributes attrs
    ) {
        sessionGeneration++;
        this.active = true;
        this.playlist.clear();
        this.playlist.addAll(items);
        this.currentIndex = playlist.isEmpty()
                ? C.INDEX_UNSET
                : Math.max(0, Math.min(startIndex, playlist.size() - 1));
        this.repeatMode = repeatMode;
        this.targetVolume = Float.isFinite(volume) ? Math.max(0f, Math.min(1f, volume)) : 1.0f;
        this.duckedByFocus = false;
        this.playbackParameters = params != null ? params : PlaybackParameters.DEFAULT;
        this.media3AudioAttributes = attrs != null ? attrs : androidx.media3.common.AudioAttributes.DEFAULT;
        this.playerError = null;
        this.positionMs = Math.max(0L, startPosMs);
        this.pendingSeekTargetMs = C.TIME_UNSET;
        this.pendingSeekUntilMs = 0L;
        this.bufferedPositionMs = this.positionMs;
        this.durationMs = extractDurationMsFromItem(getActiveItem());
        this.playWhenReady = shouldPlay;
        this.playbackState = currentIndex != C.INDEX_UNSET ? STATE_BUFFERING : STATE_IDLE;
        this.isLoading = currentIndex != C.INDEX_UNSET;
        this.reachedPlayingForCurrentItem = false;
        this.retriedInitialPause = false;

        registerBecomingNoisyReceiver();
        if (shouldPlay) {
            requestFocus();
        }
        invalidateState();

        MediaItem item = getActiveItem();
        String videoId = extractVideoId(item);
        if (videoId.isEmpty()) {
            onIframeError(-1, "Missing YouTube video ID for fallback playback");
            return;
        }
        iframeEngine.setVolume(targetVolume);
        iframeEngine.setPlaybackRate(playbackParameters.speed);
        iframeEngine.loadVideo(videoId, this.positionMs / 1000.0, shouldPlay);
    }

    void deactivate() {
        if (!active && !receiversRegistered) return;
        sessionGeneration++;
        active = false;
        playWhenReady = false;
        isLoading = false;
        duckedByFocus = false;
        playbackState = STATE_IDLE;
        iframeEngine.stop();
        abandonFocus();
        unregisterBecomingNoisyReceiver();
        hostCallbacks.onFallbackPlayingStateChanged(false);
    }

    boolean isActive() {
        return active;
    }

    @Override
    protected State getState() {
        List<MediaItemData> itemDataList = new ArrayList<>(playlist.size());
        for (int i = 0; i < playlist.size(); i++) {
            MediaItem item = playlist.get(i);
            long durUs = C.TIME_UNSET;
            if (i == currentIndex && durationMs != C.TIME_UNSET && durationMs > 0L) {
                durUs = durationMs * 1000L;
            } else {
                long metaDur = extractDurationMsFromItem(item);
                if (metaDur > 0L) {
                    durUs = metaDur * 1000L;
                }
            }
            MediaItemData.Builder itemBuilder = new MediaItemData.Builder("iframe:" + i + ":" + item.mediaId)
                    .setMediaItem(item)
                    .setMediaMetadata(item.mediaMetadata)
                    .setIsSeekable(true);
            if (durUs != C.TIME_UNSET && durUs > 0L) {
                itemBuilder.setDurationUs(durUs);
            }
            itemDataList.add(itemBuilder.build());
        }

        boolean activelyRunning = active && playbackState == STATE_READY && playWhenReady && !duckedByFocus;
        PositionSupplier posSupplier = activelyRunning
                ? PositionSupplier.getExtrapolating(positionMs, playbackParameters.speed)
                : PositionSupplier.getConstant(positionMs);

        return new State.Builder()
                .setAvailableCommands(AVAILABLE_COMMANDS)
                .setPlaylist(itemDataList)
                .setCurrentMediaItemIndex(playlist.isEmpty() ? C.INDEX_UNSET : currentIndex)
                .setRepeatMode(repeatMode)
                .setPlayWhenReady(playWhenReady, PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
                .setPlaybackState(playbackState)
                .setIsLoading(isLoading)
                .setPlayerError(playerError)
                .setPlaybackParameters(playbackParameters)
                .setAudioAttributes(media3AudioAttributes)
                .setVolume(targetVolume)
                .setContentPositionMs(posSupplier)
                .setContentBufferedPositionMs(PositionSupplier.getConstant(bufferedPositionMs))
                .build();
    }

    @Override
    protected ListenableFuture<?> handleSetPlayWhenReady(boolean playWhenReady) {
        if (playWhenReady && (playerError != null || playbackState == STATE_IDLE)
                && currentIndex >= 0 && currentIndex < playlist.size()) {
            switchToExoPlayer(currentIndex, Math.max(0L, positionMs), true, false);
            return Futures.immediateVoidFuture();
        }
        this.playWhenReady = playWhenReady;
        if (playWhenReady) {
            playerError = null;
            if (playbackState == STATE_ENDED) {
                positionMs = 0L;
                playbackState = STATE_BUFFERING;
                iframeEngine.seekTo(0.0);
            }
            requestFocus();
            iframeEngine.play();
            hostCallbacks.onFallbackPlayingStateChanged(true);
        } else {
            iframeEngine.pause();
            abandonFocus();
            hostCallbacks.onFallbackPlayingStateChanged(false);
        }
        invalidateState();
        return Futures.immediateVoidFuture();
    }

    @Override
    protected ListenableFuture<?> handlePrepare() {
        if (currentIndex >= 0 && currentIndex < playlist.size() && playbackState == STATE_IDLE) {
            String vid = extractVideoId(playlist.get(currentIndex));
            if (!vid.isEmpty()) {
                playerError = null;
                playbackState = STATE_BUFFERING;
                isLoading = true;
                reachedPlayingForCurrentItem = false;
                retriedInitialPause = false;
                iframeEngine.loadVideo(vid, positionMs / 1000.0, playWhenReady);
                invalidateState();
            }
        }
        return Futures.immediateVoidFuture();
    }

    @Override
    protected ListenableFuture<?> handleStop() {
        deactivate();
        invalidateState();
        return Futures.immediateVoidFuture();
    }

    @Override
    protected ListenableFuture<?> handleSetRepeatMode(int repeatMode) {
        this.repeatMode = repeatMode;
        invalidateState();
        return Futures.immediateVoidFuture();
    }

    @Override
    protected ListenableFuture<?> handleSetVolume(float volume) {
        this.targetVolume = Float.isFinite(volume) ? Math.max(0f, Math.min(1f, volume)) : 1.0f;
        iframeEngine.setVolume(duckedByFocus ? Math.min(targetVolume, 0.25f) : targetVolume);
        invalidateState();
        return Futures.immediateVoidFuture();
    }

    @Override
    protected ListenableFuture<?> handleSetPlaybackParameters(@NonNull PlaybackParameters playbackParameters) {
        this.playbackParameters = playbackParameters;
        iframeEngine.setPlaybackRate(playbackParameters.speed);
        invalidateState();
        return Futures.immediateVoidFuture();
    }

    @Override
    protected ListenableFuture<?> handleSeek(int mediaItemIndex, long positionMs, int seekCommand) {
        int clampedIdx = playlist.isEmpty()
                ? C.INDEX_UNSET
                : (mediaItemIndex == C.INDEX_UNSET
                        ? Math.max(0, Math.min(currentIndex, playlist.size() - 1))
                        : Math.max(0, Math.min(mediaItemIndex, playlist.size() - 1)));
        long safePos = positionMs == C.TIME_UNSET ? 0L : Math.max(0L, positionMs);

        if (clampedIdx != C.INDEX_UNSET && clampedIdx != currentIndex) {
            switchToExoPlayer(clampedIdx, safePos, playWhenReady, false);
            return Futures.immediateVoidFuture();
        }

        this.positionMs = safePos;
        this.pendingSeekTargetMs = safePos;
        this.pendingSeekUntilMs = SystemClock.elapsedRealtime() + 2500L;
        this.bufferedPositionMs = Math.max(this.bufferedPositionMs, safePos);
        if (playbackState == STATE_ENDED) {
            playbackState = STATE_READY;
        }
        iframeEngine.seekTo(safePos / 1000.0);
        invalidateState();
        return Futures.immediateVoidFuture();
    }

    @Override
    protected ListenableFuture<?> handleSetMediaItems(
            @NonNull List<MediaItem> mediaItems,
            int startIndex,
            long startPositionMs
    ) {
        List<MediaItem> snapshotItems = new ArrayList<>(mediaItems);
        int idx = snapshotItems.isEmpty() ? 0 : Math.max(0, Math.min(startIndex, snapshotItems.size() - 1));
        long pos = startPositionMs == C.TIME_UNSET ? 0L : Math.max(0L, startPositionMs);
        switchToExoPlayer(snapshotItems, idx, pos, playWhenReady, false);
        return Futures.immediateVoidFuture();
    }

    @Override
    protected ListenableFuture<?> handleAddMediaItems(int index, @NonNull List<MediaItem> mediaItems) {
        int insertAt = Math.max(0, Math.min(index, playlist.size()));
        playlist.addAll(insertAt, mediaItems);
        if (currentIndex == C.INDEX_UNSET && !playlist.isEmpty()) {
            currentIndex = 0;
        } else if (insertAt <= currentIndex && currentIndex != C.INDEX_UNSET) {
            currentIndex += mediaItems.size();
        }
        invalidateState();
        return Futures.immediateVoidFuture();
    }

    @Override
    protected ListenableFuture<?> handleMoveMediaItems(int fromIndex, int toIndex, int newIndex) {
        int size = playlist.size();
        if (fromIndex < 0 || toIndex > size || fromIndex >= toIndex || newIndex < 0 || newIndex > size) {
            return Futures.immediateVoidFuture();
        }
        MediaItem currItem = getActiveItem();
        List<MediaItem> sub = new ArrayList<>(playlist.subList(fromIndex, toIndex));
        playlist.subList(fromIndex, toIndex).clear();
        int adjustedNew = Math.max(0, Math.min(newIndex, playlist.size()));
        playlist.addAll(adjustedNew, sub);
        if (currItem != null) {
            int found = playlist.indexOf(currItem);
            if (found >= 0) currentIndex = found;
        }
        invalidateState();
        return Futures.immediateVoidFuture();
    }

    @Override
    protected ListenableFuture<?> handleReplaceMediaItems(
            int fromIndex,
            int toIndex,
            @NonNull List<MediaItem> mediaItems
    ) {
        int from = Math.max(0, Math.min(fromIndex, playlist.size()));
        int to = Math.max(from, Math.min(toIndex, playlist.size()));
        MediaItem currItem = getActiveItem();
        playlist.subList(from, to).clear();
        playlist.addAll(from, mediaItems);
        if (playlist.isEmpty()) {
            currentIndex = C.INDEX_UNSET;
        } else if (currItem != null) {
            int found = playlist.indexOf(currItem);
            currentIndex = found >= 0 ? found : Math.max(0, Math.min(currentIndex, playlist.size() - 1));
        }
        invalidateState();
        return Futures.immediateVoidFuture();
    }

    @Override
    protected ListenableFuture<?> handleRemoveMediaItems(int fromIndex, int toIndex) {
        int from = Math.max(0, Math.min(fromIndex, playlist.size()));
        int to = Math.max(from, Math.min(toIndex, playlist.size()));
        if (from == to) return Futures.immediateVoidFuture();

        boolean removedCurrent = currentIndex >= from && currentIndex < to;
        playlist.subList(from, to).clear();
        if (playlist.isEmpty()) {
            currentIndex = C.INDEX_UNSET;
            deactivate();
            invalidateState();
            return Futures.immediateVoidFuture();
        }
        if (removedCurrent) {
            int nextIdx = Math.max(0, Math.min(from, playlist.size() - 1));
            switchToExoPlayer(nextIdx, 0L, playWhenReady, false);
            return Futures.immediateVoidFuture();
        }
        if (currentIndex >= to) {
            currentIndex -= (to - from);
        }
        invalidateState();
        return Futures.immediateVoidFuture();
    }

    @Override
    protected ListenableFuture<?> handleRelease() {
        deactivate();
        iframeEngine.removeListener(this);
        return Futures.immediateVoidFuture();
    }

    @Override
    public void onIframeReady() {
        // Pending load (if any) executes automatically in youtube_iframe_player.html.
    }

    @Override
    public void onIframeStateChanged(int ytState, double currentTimeSec, double durationSec) {
        if (!active) return;
        updateDurationAndPosition(currentTimeSec, durationSec);
        switch (ytState) {
            case YouTubeIframeEngine.YT_STATE_BUFFERING -> {
                playbackState = STATE_BUFFERING;
                isLoading = true;
                invalidateState();
            }
            case YouTubeIframeEngine.YT_STATE_PLAYING -> {
                if (!playWhenReady) {
                    iframeEngine.pause();
                    playbackState = STATE_READY;
                    isLoading = false;
                    hostCallbacks.onFallbackPlayingStateChanged(false);
                    invalidateState();
                    return;
                }
                reachedPlayingForCurrentItem = true;
                retriedInitialPause = false;
                playbackState = STATE_READY;
                isLoading = false;
                playerError = null;
                hostCallbacks.onFallbackPlayingStateChanged(true);
                invalidateState();
            }
            case YouTubeIframeEngine.YT_STATE_PAUSED -> {
                if (playbackState == STATE_BUFFERING
                        && playWhenReady
                        && !reachedPlayingForCurrentItem
                        && !retriedInitialPause) {
                    retriedInitialPause = true;
                    iframeEngine.play();
                    return;
                }
                if (playbackState == STATE_BUFFERING || playbackState == STATE_READY) {
                    playbackState = STATE_READY;
                    isLoading = false;
                    playWhenReady = false;
                    hostCallbacks.onFallbackPlayingStateChanged(false);
                    invalidateState();
                }
            }
            case YouTubeIframeEngine.YT_STATE_CUED -> {
                if (playWhenReady) {
                    iframeEngine.play();
                }
            }
            case YouTubeIframeEngine.YT_STATE_ENDED -> handleTrackEnded();
            default -> {
                // UNSTARTED
            }
        }
    }

    @Override
    public void onIframeTimeUpdate(double currentTimeSec, double durationSec, double loadedFraction) {
        if (!active) return;
        long prevPos = positionMs;
        long prevDur = durationMs;
        updateDurationAndPosition(currentTimeSec, durationSec);
        if (durationMs > 0L && loadedFraction > 0.0) {
            bufferedPositionMs = Math.min(durationMs, Math.round(durationMs * Math.min(1.0, loadedFraction)));
        }
        if (prevDur != durationMs || Math.abs(positionMs - prevPos) >= 800L) {
            invalidateState();
        }
    }

    @Override
    public void onIframeError(int errorCode, String message) {
        if (!active) return;
        playbackState = STATE_IDLE;
        isLoading = false;
        playWhenReady = false;
        playerError = new PlaybackException(
                message != null ? message : YouTubeIframeEngine.describeIframeError(errorCode),
                null,
                PlaybackException.ERROR_CODE_REMOTE_ERROR
        );
        abandonFocus();
        hostCallbacks.onFallbackPlayingStateChanged(false);
        invalidateState();
    }

    private void handleTrackEnded() {
        if (!active) return;
        if (repeatMode == REPEAT_MODE_ONE && currentIndex >= 0 && currentIndex < playlist.size()) {
            positionMs = 0L;
            playbackState = STATE_BUFFERING;
            iframeEngine.seekTo(0.0);
            iframeEngine.play();
            invalidateState();
            return;
        }
        int nextIdx = computeNextIndex();
        if (nextIdx != C.INDEX_UNSET) {
            switchToExoPlayer(nextIdx, 0L, true, true);
            return;
        }
        playbackState = STATE_ENDED;
        playWhenReady = false;
        isLoading = false;
        if (durationMs != C.TIME_UNSET && durationMs > 0L) {
            positionMs = durationMs;
        }
        abandonFocus();
        hostCallbacks.onFallbackPlayingStateChanged(false);
        invalidateState();
    }

    private int computeNextIndex() {
        if (playlist.isEmpty() || currentIndex == C.INDEX_UNSET) return C.INDEX_UNSET;
        if (currentIndex + 1 < playlist.size()) return currentIndex + 1;
        if (repeatMode == REPEAT_MODE_ALL && playlist.size() > 1) return 0;
        return C.INDEX_UNSET;
    }

    private void updateDurationAndPosition(double currentTimeSec, double durationSec) {
        if (Double.isFinite(currentTimeSec) && currentTimeSec >= 0.0) {
            long incomingMs = Math.round(currentTimeSec * 1000.0);
            if (pendingSeekTargetMs != C.TIME_UNSET) {
                if (Math.abs(incomingMs - pendingSeekTargetMs) <= 2000L
                        || SystemClock.elapsedRealtime() >= pendingSeekUntilMs) {
                    pendingSeekTargetMs = C.TIME_UNSET;
                    pendingSeekUntilMs = 0L;
                    positionMs = incomingMs;
                }
            } else {
                positionMs = incomingMs;
            }
        }
        if (Double.isFinite(durationSec) && durationSec > 0.0) {
            durationMs = Math.round(durationSec * 1000.0);
        }
    }

    @Nullable
    private MediaItem getActiveItem() {
        if (currentIndex < 0 || currentIndex >= playlist.size()) return null;
        return playlist.get(currentIndex);
    }

    private static long extractDurationMsFromItem(@Nullable MediaItem item) {
        if (item == null || item.mediaMetadata.extras == null) return C.TIME_UNSET;
        int sec = item.mediaMetadata.extras.getInt("durationSec", 0);
        return sec > 0 ? sec * 1000L : C.TIME_UNSET;
    }

    private void switchToExoPlayer(
            int targetIdx,
            long startPosMs,
            boolean keepPlayWhenReady,
            boolean autoTransition
    ) {
        switchToExoPlayer(new ArrayList<>(playlist), targetIdx, startPosMs, keepPlayWhenReady, autoTransition);
    }

    private void switchToExoPlayer(
            @NonNull List<MediaItem> queueItems,
            int targetIdx,
            long startPosMs,
            boolean keepPlayWhenReady,
            boolean autoTransition
    ) {
        int rep = repeatMode;
        float vol = targetVolume;
        deactivate();
        hostCallbacks.onSwitchToExoPlayerRequested(
                queueItems,
                targetIdx,
                startPosMs,
                keepPlayWhenReady,
                rep,
                vol,
                autoTransition
        );
    }

    static String extractVideoId(@Nullable MediaItem item) {
        if (item == null) return "";
        if (item.mediaMetadata.extras != null) {
            String source = item.mediaMetadata.extras.getString("source", "");
            if ("local".equalsIgnoreCase(source)) {
                return "";
            }
            String vid = YouTubeIframeEngine.extractCleanVideoId(
                    item.mediaMetadata.extras.getString("youtubeVideoId", "")
            );
            if (!vid.isEmpty()) return vid;
        }
        if (item.localConfiguration != null) {
            String cacheVid = YouTubeIframeEngine.extractCleanVideoId(item.localConfiguration.customCacheKey);
            if (!cacheVid.isEmpty()) {
                return cacheVid;
            }
            Uri uri = item.localConfiguration.uri;
            if (uri != null && RiVibePlaybackService.NATIVE_TRACK_SCHEME.equals(uri.getScheme())) {
                String segVid = YouTubeIframeEngine.extractCleanVideoId(uri.getLastPathSegment());
                if (!segVid.isEmpty()) return segVid;
            }
        }
        return "";
    }

    private void requestFocus() {
        // Intentionally no-op: Chromium WebView's internal AudioFocusDelegate already
        // requests and manages system AUDIOFOCUS_GAIN for the embedded YouTube IFrame.
        // Requesting a separate AudioFocusRequest here causes Chromium and
        // IframeMedia3Player to ping-pong AUDIOFOCUS_LOSS (-1) and pause playback.
    }

    private void abandonFocus() {
        // Managed by Chromium WebView's AudioFocusDelegate alongside iframeEngine.pause()/stop().
    }

    private void registerBecomingNoisyReceiver() {
        if (receiversRegistered) return;
        ContextCompat.registerReceiver(
                appContext,
                noisyReceiver,
                new IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
                ContextCompat.RECEIVER_NOT_EXPORTED
        );
        receiversRegistered = true;
    }

    private void unregisterBecomingNoisyReceiver() {
        if (!receiversRegistered) return;
        try {
            appContext.unregisterReceiver(noisyReceiver);
        } catch (IllegalArgumentException ignored) {}
        receiversRegistered = false;
    }
}
