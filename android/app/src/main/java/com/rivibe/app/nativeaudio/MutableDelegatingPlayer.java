package com.rivibe.app.nativeaudio;

import android.os.Looper;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.TextureView;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.media3.common.AudioAttributes;
import androidx.media3.common.C;
import androidx.media3.common.DeviceInfo;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MediaMetadata;
import androidx.media3.common.Metadata;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.PlaybackParameters;
import androidx.media3.common.Player;
import androidx.media3.common.Timeline;
import androidx.media3.common.TrackSelectionParameters;
import androidx.media3.common.Tracks;
import androidx.media3.common.VideoSize;
import androidx.media3.common.text.Cue;
import androidx.media3.common.text.CueGroup;
import androidx.media3.common.util.Size;
import androidx.media3.common.util.UnstableApi;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.CopyOnWriteArraySet;

/**
 * Mutable delegating Media3 Player wrapper that keeps a single MediaSession bound
 * while allowing atomic swaps between primary/standby ExoPlayers and the hidden IFrame fallback.
 */
@OptIn(markerClass = UnstableApi.class)
final class MutableDelegatingPlayer implements Player {

    interface TransportHooks {
        boolean isCrossfadeRamping();
        default boolean isVolumeRampActive() {
            return isCrossfadeRamping();
        }
        default boolean isSwitchFadingOut() {
            return false;
        }
        boolean onDelegatePlayerError(@NonNull Player failingDelegate, @NonNull PlaybackException error);
        void onUserPauseOrStop();
        void onSeekInitiated();
        void onMediaItemsReplaced();
        void onQueueTailModified();
        void onRepeatModeChanged(int repeatMode);
        void onTargetVolumeChanged(float volume);
        default boolean onSongSwitchRequested(@NonNull Runnable switchAction) {
            return false;
        }
        default boolean onBlendToIndexRequested(int targetIndex, long positionMs) {
            return false;
        }
        default boolean onBlendToMediaItemsRequested(
                @NonNull List<MediaItem> mediaItems,
                int startIndex,
                long startPositionMs
        ) {
            return false;
        }
    }

    private final CopyOnWriteArraySet<Listener> listeners = new CopyOnWriteArraySet<>();
    private final TransportHooks hooks;
    private Player delegate;
    private boolean suppressingErrorChanged = false;
    private float targetVolume = 1.0f;

    private final Listener delegateListener = new Listener() {
        @Override
        public void onEvents(@NonNull Player player, @NonNull Events events) {
            if (hooks.isCrossfadeRamping()) {
                return;
            }
            for (Listener l : listeners) {
                l.onEvents(MutableDelegatingPlayer.this, events);
            }
        }

        @Override
        public void onTimelineChanged(@NonNull Timeline timeline, int reason) {
            for (Listener l : listeners) {
                l.onTimelineChanged(timeline, reason);
            }
        }

        @Override
        public void onMediaItemTransition(@Nullable MediaItem mediaItem, int reason) {
            if (hooks.isCrossfadeRamping() && reason == MEDIA_ITEM_TRANSITION_REASON_AUTO) {
                return;
            }
            for (Listener l : listeners) {
                l.onMediaItemTransition(mediaItem, reason);
            }
        }

        @Override
        public void onTracksChanged(@NonNull Tracks tracks) {
            for (Listener l : listeners) {
                l.onTracksChanged(tracks);
            }
        }

        @Override
        public void onMediaMetadataChanged(@NonNull MediaMetadata mediaMetadata) {
            for (Listener l : listeners) {
                l.onMediaMetadataChanged(mediaMetadata);
            }
        }

        @Override
        public void onPlaylistMetadataChanged(@NonNull MediaMetadata mediaMetadata) {
            for (Listener l : listeners) {
                l.onPlaylistMetadataChanged(mediaMetadata);
            }
        }

        @Override
        public void onIsLoadingChanged(boolean isLoading) {
            for (Listener l : listeners) {
                l.onIsLoadingChanged(isLoading);
            }
        }

        @Override
        @SuppressWarnings("deprecation")
        public void onLoadingChanged(boolean isLoading) {
            for (Listener l : listeners) {
                l.onLoadingChanged(isLoading);
            }
        }

        @Override
        public void onAvailableCommandsChanged(@NonNull Commands availableCommands) {
            Commands merged = mergeCustomCommands(availableCommands);
            for (Listener l : listeners) {
                l.onAvailableCommandsChanged(merged);
            }
        }

        @Override
        public void onTrackSelectionParametersChanged(@NonNull TrackSelectionParameters parameters) {
            for (Listener l : listeners) {
                l.onTrackSelectionParametersChanged(parameters);
            }
        }

        @Override
        @SuppressWarnings("deprecation")
        public void onPlayerStateChanged(boolean playWhenReady, int playbackState) {
            if (hooks.isCrossfadeRamping() && (playbackState == STATE_ENDED || !playWhenReady)) {
                return;
            }
            for (Listener l : listeners) {
                l.onPlayerStateChanged(playWhenReady, playbackState);
            }
        }

        @Override
        public void onPlaybackStateChanged(int playbackState) {
            if (hooks.isCrossfadeRamping() && playbackState == STATE_ENDED) {
                return;
            }
            for (Listener l : listeners) {
                l.onPlaybackStateChanged(playbackState);
            }
        }

        @Override
        public void onPlayWhenReadyChanged(boolean playWhenReady, int reason) {
            if (hooks.isCrossfadeRamping() && !playWhenReady) {
                return;
            }
            for (Listener l : listeners) {
                l.onPlayWhenReadyChanged(playWhenReady, reason);
            }
        }

        @Override
        public void onPlaybackSuppressionReasonChanged(int playbackSuppressionReason) {
            for (Listener l : listeners) {
                l.onPlaybackSuppressionReasonChanged(playbackSuppressionReason);
            }
        }

        @Override
        public void onIsPlayingChanged(boolean isPlaying) {
            if (hooks.isCrossfadeRamping() && !isPlaying) {
                return;
            }
            for (Listener l : listeners) {
                l.onIsPlayingChanged(isPlaying);
            }
        }

        @Override
        public void onRepeatModeChanged(int repeatMode) {
            for (Listener l : listeners) {
                l.onRepeatModeChanged(repeatMode);
            }
        }

        @Override
        public void onShuffleModeEnabledChanged(boolean shuffleModeEnabled) {
            for (Listener l : listeners) {
                l.onShuffleModeEnabledChanged(shuffleModeEnabled);
            }
        }

        @Override
        public void onPlayerError(@NonNull PlaybackException error) {
            if (hooks.onDelegatePlayerError(delegate, error)) {
                return;
            }
            for (Listener l : listeners) {
                l.onPlayerError(error);
            }
        }

        @Override
        public void onPlayerErrorChanged(@Nullable PlaybackException error) {
            if (suppressingErrorChanged && error != null) {
                return;
            }
            for (Listener l : listeners) {
                l.onPlayerErrorChanged(error);
            }
        }

        @Override
        @SuppressWarnings("deprecation")
        public void onPositionDiscontinuity(int reason) {
            for (Listener l : listeners) {
                l.onPositionDiscontinuity(reason);
            }
        }

        @Override
        public void onPositionDiscontinuity(
                @NonNull PositionInfo oldPosition,
                @NonNull PositionInfo newPosition,
                int reason
        ) {
            for (Listener l : listeners) {
                l.onPositionDiscontinuity(oldPosition, newPosition, reason);
            }
        }

        @Override
        public void onPlaybackParametersChanged(@NonNull PlaybackParameters playbackParameters) {
            for (Listener l : listeners) {
                l.onPlaybackParametersChanged(playbackParameters);
            }
        }

        @Override
        public void onSeekBackIncrementChanged(long seekBackIncrementMs) {
            for (Listener l : listeners) {
                l.onSeekBackIncrementChanged(seekBackIncrementMs);
            }
        }

        @Override
        public void onSeekForwardIncrementChanged(long seekForwardIncrementMs) {
            for (Listener l : listeners) {
                l.onSeekForwardIncrementChanged(seekForwardIncrementMs);
            }
        }

        @Override
        public void onMaxSeekToPreviousPositionChanged(long maxSeekToPreviousPositionMs) {
            for (Listener l : listeners) {
                l.onMaxSeekToPreviousPositionChanged(maxSeekToPreviousPositionMs);
            }
        }

        @Override
        public void onAudioSessionIdChanged(int audioSessionId) {
            for (Listener l : listeners) {
                l.onAudioSessionIdChanged(audioSessionId);
            }
        }

        @Override
        public void onAudioAttributesChanged(@NonNull AudioAttributes audioAttributes) {
            for (Listener l : listeners) {
                l.onAudioAttributesChanged(audioAttributes);
            }
        }

        @Override
        public void onVolumeChanged(float volume) {
            if (hooks.isCrossfadeRamping()) {
                return;
            }
            for (Listener l : listeners) {
                l.onVolumeChanged(volume);
            }
        }

        @Override
        public void onSkipSilenceEnabledChanged(boolean skipSilenceEnabled) {
            for (Listener l : listeners) {
                l.onSkipSilenceEnabledChanged(skipSilenceEnabled);
            }
        }

        @Override
        public void onDeviceInfoChanged(@NonNull DeviceInfo deviceInfo) {
            for (Listener l : listeners) {
                l.onDeviceInfoChanged(deviceInfo);
            }
        }

        @Override
        public void onDeviceVolumeChanged(int volume, boolean muted) {
            for (Listener l : listeners) {
                l.onDeviceVolumeChanged(volume, muted);
            }
        }

        @Override
        public void onVideoSizeChanged(@NonNull VideoSize videoSize) {
            for (Listener l : listeners) {
                l.onVideoSizeChanged(videoSize);
            }
        }

        @Override
        public void onSurfaceSizeChanged(int width, int height) {
            for (Listener l : listeners) {
                l.onSurfaceSizeChanged(width, height);
            }
        }

        @Override
        public void onRenderedFirstFrame() {
            for (Listener l : listeners) {
                l.onRenderedFirstFrame();
            }
        }

        @Override
        @SuppressWarnings("deprecation")
        public void onCues(@NonNull List<Cue> cues) {
            for (Listener l : listeners) {
                l.onCues(cues);
            }
        }

        @Override
        public void onCues(@NonNull CueGroup cueGroup) {
            for (Listener l : listeners) {
                l.onCues(cueGroup);
            }
        }

        @Override
        public void onMetadata(@NonNull Metadata metadata) {
            for (Listener l : listeners) {
                l.onMetadata(metadata);
            }
        }
    };

    MutableDelegatingPlayer(@NonNull Player initialDelegate, @NonNull TransportHooks hooks) {
        this.delegate = initialDelegate;
        this.hooks = hooks;
        this.delegate.addListener(delegateListener);
    }

    @NonNull
    Player getDelegate() {
        return delegate;
    }

    float getTargetVolume() {
        return targetVolume;
    }

    void setSuppressingErrorChanged(boolean suppress) {
        this.suppressingErrorChanged = suppress;
    }

    void restoreDelegateSilent(@NonNull Player nextPrimary) {
        Player oldPrimary = this.delegate;
        if (oldPrimary != nextPrimary) {
            oldPrimary.removeListener(delegateListener);
            this.delegate = nextPrimary;
            nextPrimary.addListener(delegateListener);
        }
    }

    void swapDelegate(@NonNull Player nextPrimary, boolean emitAutoAdvance) {
        Player oldPrimary = this.delegate;
        if (oldPrimary != nextPrimary) {
            oldPrimary.removeListener(delegateListener);
            this.delegate = nextPrimary;
            nextPrimary.addListener(delegateListener);
        }

        int transitionReason = emitAutoAdvance
                ? MEDIA_ITEM_TRANSITION_REASON_AUTO
                : MEDIA_ITEM_TRANSITION_REASON_PLAYLIST_CHANGED;

        Timeline timeline = nextPrimary.getCurrentTimeline();
        MediaMetadata metadata = nextPrimary.getMediaMetadata();
        MediaItem currentItem = nextPrimary.getCurrentMediaItem();
        int playbackState = nextPrimary.getPlaybackState();
        boolean playWhenReady = nextPrimary.getPlayWhenReady();
        boolean isPlaying = nextPrimary.isPlaying();
        int audioSessionId = nextPrimary.getAudioSessionId();
        PlaybackParameters playbackParams = nextPrimary.getPlaybackParameters();

        for (Listener l : listeners) {
            l.onTimelineChanged(timeline, TIMELINE_CHANGE_REASON_PLAYLIST_CHANGED);
            l.onMediaMetadataChanged(metadata);
            l.onMediaItemTransition(currentItem, transitionReason);
            l.onPlaybackStateChanged(playbackState);
            l.onPlayWhenReadyChanged(playWhenReady, PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST);
            l.onIsPlayingChanged(isPlaying);
            l.onAudioSessionIdChanged(audioSessionId);
            l.onPlaybackParametersChanged(playbackParams);
            l.onVolumeChanged(targetVolume);
        }
    }

    private static Commands mergeCustomCommands(Commands base) {
        return base.buildUpon()
                .addAll(
                        COMMAND_SEEK_TO_NEXT,
                        COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
                        COMMAND_SEEK_TO_PREVIOUS,
                        COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM
                )
                .build();
    }

    @Override
    @NonNull
    public Looper getApplicationLooper() {
        return delegate.getApplicationLooper();
    }

    @Override
    public void addListener(@NonNull Listener listener) {
        listeners.add(listener);
    }

    @Override
    public void removeListener(@NonNull Listener listener) {
        listeners.remove(listener);
    }

    @Override
    public void setMediaItems(@NonNull List<MediaItem> mediaItems) {
        if (!mediaItems.isEmpty() && hooks.onBlendToMediaItemsRequested(mediaItems, 0, 0L)) {
            return;
        }
        Runnable action = () -> {
            hooks.onMediaItemsReplaced();
            delegate.setMediaItems(mediaItems);
        };
        if (!hooks.onSongSwitchRequested(action)) {
            action.run();
        }
    }

    @Override
    public void setMediaItems(@NonNull List<MediaItem> mediaItems, boolean resetPosition) {
        if (resetPosition && !mediaItems.isEmpty()
                && hooks.onBlendToMediaItemsRequested(mediaItems, 0, 0L)) {
            return;
        }
        Runnable action = () -> {
            hooks.onMediaItemsReplaced();
            delegate.setMediaItems(mediaItems, resetPosition);
        };
        if (!hooks.onSongSwitchRequested(action)) {
            action.run();
        }
    }

    @Override
    public void setMediaItems(@NonNull List<MediaItem> mediaItems, int startIndex, long startPositionMs) {
        if (!mediaItems.isEmpty()
                && hooks.onBlendToMediaItemsRequested(mediaItems, startIndex, startPositionMs)) {
            return;
        }
        Runnable action = () -> {
            hooks.onMediaItemsReplaced();
            delegate.setMediaItems(mediaItems, startIndex, startPositionMs);
        };
        if (!hooks.onSongSwitchRequested(action)) {
            action.run();
        }
    }

    @Override
    public void setMediaItem(@NonNull MediaItem mediaItem) {
        if (hooks.onBlendToMediaItemsRequested(Collections.singletonList(mediaItem), 0, 0L)) {
            return;
        }
        Runnable action = () -> {
            hooks.onMediaItemsReplaced();
            delegate.setMediaItem(mediaItem);
        };
        if (!hooks.onSongSwitchRequested(action)) {
            action.run();
        }
    }

    @Override
    public void setMediaItem(@NonNull MediaItem mediaItem, long startPositionMs) {
        if (hooks.onBlendToMediaItemsRequested(
                Collections.singletonList(mediaItem), 0, startPositionMs)) {
            return;
        }
        Runnable action = () -> {
            hooks.onMediaItemsReplaced();
            delegate.setMediaItem(mediaItem, startPositionMs);
        };
        if (!hooks.onSongSwitchRequested(action)) {
            action.run();
        }
    }

    @Override
    public void setMediaItem(@NonNull MediaItem mediaItem, boolean resetPosition) {
        if (resetPosition && hooks.onBlendToMediaItemsRequested(
                Collections.singletonList(mediaItem), 0, 0L)) {
            return;
        }
        Runnable action = () -> {
            hooks.onMediaItemsReplaced();
            delegate.setMediaItem(mediaItem, resetPosition);
        };
        if (!hooks.onSongSwitchRequested(action)) {
            action.run();
        }
    }

    @Override
    public void addMediaItem(@NonNull MediaItem mediaItem) {
        delegate.addMediaItem(mediaItem);
        hooks.onQueueTailModified();
    }

    @Override
    public void addMediaItem(int index, @NonNull MediaItem mediaItem) {
        delegate.addMediaItem(index, mediaItem);
        hooks.onQueueTailModified();
    }

    @Override
    public void addMediaItems(@NonNull List<MediaItem> mediaItems) {
        delegate.addMediaItems(mediaItems);
        hooks.onQueueTailModified();
    }

    @Override
    public void addMediaItems(int index, @NonNull List<MediaItem> mediaItems) {
        delegate.addMediaItems(index, mediaItems);
        hooks.onQueueTailModified();
    }

    @Override
    public void moveMediaItem(int currentIndex, int newIndex) {
        delegate.moveMediaItem(currentIndex, newIndex);
        hooks.onQueueTailModified();
    }

    @Override
    public void moveMediaItems(int fromIndex, int toIndex, int newIndex) {
        delegate.moveMediaItems(fromIndex, toIndex, newIndex);
        hooks.onQueueTailModified();
    }

    @Override
    public void replaceMediaItem(int index, @NonNull MediaItem mediaItem) {
        delegate.replaceMediaItem(index, mediaItem);
        hooks.onQueueTailModified();
    }

    @Override
    public void replaceMediaItems(int fromIndex, int toIndex, @NonNull List<MediaItem> mediaItems) {
        delegate.replaceMediaItems(fromIndex, toIndex, mediaItems);
        hooks.onQueueTailModified();
    }

    @Override
    public void removeMediaItem(int index) {
        delegate.removeMediaItem(index);
        hooks.onQueueTailModified();
    }

    @Override
    public void removeMediaItems(int fromIndex, int toIndex) {
        delegate.removeMediaItems(fromIndex, toIndex);
        hooks.onQueueTailModified();
    }

    @Override
    public void clearMediaItems() {
        hooks.onMediaItemsReplaced();
        delegate.clearMediaItems();
    }

    @Override
    public boolean isCommandAvailable(int command) {
        if (command == COMMAND_SEEK_TO_NEXT
                || command == COMMAND_SEEK_TO_NEXT_MEDIA_ITEM
                || command == COMMAND_SEEK_TO_PREVIOUS
                || command == COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM) {
            return true;
        }
        return delegate.isCommandAvailable(command);
    }

    @Override
    public boolean canAdvertiseSession() {
        return delegate.canAdvertiseSession();
    }

    @Override
    @NonNull
    public Commands getAvailableCommands() {
        return mergeCustomCommands(delegate.getAvailableCommands());
    }

    @Override
    public void prepare() {
        if (hooks.isSwitchFadingOut()) {
            return;
        }
        delegate.prepare();
    }

    @Override
    public int getPlaybackState() {
        return delegate.getPlaybackState();
    }

    @Override
    public int getPlaybackSuppressionReason() {
        return delegate.getPlaybackSuppressionReason();
    }

    @Override
    public boolean isPlaying() {
        return delegate.isPlaying();
    }

    @Override
    @Nullable
    public PlaybackException getPlayerError() {
        return delegate.getPlayerError();
    }

    @Override
    public void play() {
        if (hooks.isSwitchFadingOut()) {
            return;
        }
        delegate.play();
    }

    @Override
    public void pause() {
        hooks.onUserPauseOrStop();
        delegate.pause();
    }

    @Override
    public void setPlayWhenReady(boolean playWhenReady) {
        if (!playWhenReady) {
            hooks.onUserPauseOrStop();
        }
        delegate.setPlayWhenReady(playWhenReady);
    }

    @Override
    public boolean getPlayWhenReady() {
        return delegate.getPlayWhenReady();
    }

    @Override
    public void setRepeatMode(int repeatMode) {
        hooks.onRepeatModeChanged(repeatMode);
        delegate.setRepeatMode(repeatMode);
    }

    @Override
    public int getRepeatMode() {
        return delegate.getRepeatMode();
    }

    @Override
    public void setShuffleModeEnabled(boolean shuffleModeEnabled) {
        delegate.setShuffleModeEnabled(shuffleModeEnabled);
    }

    @Override
    public boolean getShuffleModeEnabled() {
        return delegate.getShuffleModeEnabled();
    }

    @Override
    public boolean isLoading() {
        return delegate.isLoading();
    }

    @Override
    public void seekToDefaultPosition() {
        hooks.onSeekInitiated();
        delegate.seekToDefaultPosition();
    }

    @Override
    public void seekToDefaultPosition(int mediaItemIndex) {
        if (mediaItemIndex != delegate.getCurrentMediaItemIndex()) {
            if (hooks.onBlendToIndexRequested(mediaItemIndex, 0L)) {
                return;
            }
            Runnable action = () -> {
                hooks.onSeekInitiated();
                delegate.seekToDefaultPosition(mediaItemIndex);
            };
            if (hooks.onSongSwitchRequested(action)) {
                return;
            }
            action.run();
            return;
        }
        hooks.onSeekInitiated();
        delegate.seekToDefaultPosition(mediaItemIndex);
    }

    @Override
    public void seekTo(long positionMs) {
        hooks.onSeekInitiated();
        delegate.seekTo(positionMs);
    }

    @Override
    public void seekTo(int mediaItemIndex, long positionMs) {
        if (mediaItemIndex != delegate.getCurrentMediaItemIndex()) {
            if (hooks.onBlendToIndexRequested(mediaItemIndex, positionMs)) {
                return;
            }
            Runnable action = () -> {
                hooks.onSeekInitiated();
                delegate.seekTo(mediaItemIndex, positionMs);
            };
            if (hooks.onSongSwitchRequested(action)) {
                return;
            }
            action.run();
            return;
        }
        hooks.onSeekInitiated();
        delegate.seekTo(mediaItemIndex, positionMs);
    }

    @Override
    public long getSeekBackIncrement() {
        return delegate.getSeekBackIncrement();
    }

    @Override
    public void seekBack() {
        hooks.onSeekInitiated();
        delegate.seekBack();
    }

    @Override
    public long getSeekForwardIncrement() {
        return delegate.getSeekForwardIncrement();
    }

    @Override
    public void seekForward() {
        hooks.onSeekInitiated();
        delegate.seekForward();
    }

    @Override
    public boolean hasPreviousMediaItem() {
        return true;
    }

    @Override
    public void seekToPreviousMediaItem() {
        if (delegate.getMediaItemCount() > 0) {
            if (delegate.getCurrentPosition() <= 3000L && delegate.hasPreviousMediaItem()) {
                int prevIdx = delegate.getPreviousMediaItemIndex();
                if (prevIdx != C.INDEX_UNSET && prevIdx != delegate.getCurrentMediaItemIndex()
                        && hooks.onBlendToIndexRequested(prevIdx, 0L)) {
                    return;
                }
                Runnable action = () -> {
                    hooks.onSeekInitiated();
                    delegate.seekToPreviousMediaItem();
                };
                if (hooks.onSongSwitchRequested(action)) {
                    return;
                }
                action.run();
            } else {
                hooks.onSeekInitiated();
                delegate.seekTo(0L);
            }
            return;
        }
        hooks.onSeekInitiated();
        if (!NativeStreamRegistry.getInstance().dispatchPreviousRequested()) {
            delegate.seekTo(0L);
        }
    }

    @Override
    public long getMaxSeekToPreviousPosition() {
        return delegate.getMaxSeekToPreviousPosition();
    }

    @Override
    public void seekToPrevious() {
        seekToPreviousMediaItem();
    }

    @Override
    public boolean hasNextMediaItem() {
        return true;
    }

    @Override
    public void seekToNextMediaItem() {
        if (delegate.hasNextMediaItem()) {
            int nextIdx = delegate.getNextMediaItemIndex();
            if (nextIdx != C.INDEX_UNSET && nextIdx != delegate.getCurrentMediaItemIndex()
                    && hooks.onBlendToIndexRequested(nextIdx, 0L)) {
                return;
            }
            Runnable action = () -> {
                hooks.onSeekInitiated();
                delegate.seekToNextMediaItem();
            };
            if (hooks.onSongSwitchRequested(action)) {
                return;
            }
            action.run();
            return;
        }
        hooks.onSeekInitiated();
        if (!NativeStreamRegistry.getInstance().dispatchNextRequested()) {
            int count = delegate.getMediaItemCount();
            if (count > 0) {
                delegate.seekToDefaultPosition(0);
            }
        }
    }

    @Override
    public void seekToNext() {
        seekToNextMediaItem();
    }

    @Override
    public void setPlaybackParameters(@NonNull PlaybackParameters playbackParameters) {
        delegate.setPlaybackParameters(playbackParameters);
    }

    @Override
    public void setPlaybackSpeed(float speed) {
        delegate.setPlaybackSpeed(speed);
    }

    @Override
    @NonNull
    public PlaybackParameters getPlaybackParameters() {
        return delegate.getPlaybackParameters();
    }

    @Override
    public void stop() {
        hooks.onUserPauseOrStop();
        delegate.stop();
    }

    @Override
    public void release() {
        delegate.release();
    }

    @Override
    @NonNull
    public Tracks getCurrentTracks() {
        return delegate.getCurrentTracks();
    }

    @Override
    @NonNull
    public TrackSelectionParameters getTrackSelectionParameters() {
        return delegate.getTrackSelectionParameters();
    }

    @Override
    public void setTrackSelectionParameters(@NonNull TrackSelectionParameters parameters) {
        delegate.setTrackSelectionParameters(parameters);
    }

    @Override
    @NonNull
    public MediaMetadata getMediaMetadata() {
        return delegate.getMediaMetadata();
    }

    @Override
    @NonNull
    public MediaMetadata getPlaylistMetadata() {
        return delegate.getPlaylistMetadata();
    }

    @Override
    public void setPlaylistMetadata(@NonNull MediaMetadata mediaMetadata) {
        delegate.setPlaylistMetadata(mediaMetadata);
    }

    @Override
    @Nullable
    public Object getCurrentManifest() {
        return delegate.getCurrentManifest();
    }

    @Override
    @NonNull
    public Timeline getCurrentTimeline() {
        return delegate.getCurrentTimeline();
    }

    @Override
    public int getCurrentPeriodIndex() {
        return delegate.getCurrentPeriodIndex();
    }

    @Override
    @SuppressWarnings("deprecation")
    public int getCurrentWindowIndex() {
        return delegate.getCurrentWindowIndex();
    }

    @Override
    public int getCurrentMediaItemIndex() {
        return delegate.getCurrentMediaItemIndex();
    }

    @Override
    @SuppressWarnings("deprecation")
    public int getNextWindowIndex() {
        return delegate.getNextWindowIndex();
    }

    @Override
    public int getNextMediaItemIndex() {
        return delegate.getNextMediaItemIndex();
    }

    @Override
    @SuppressWarnings("deprecation")
    public int getPreviousWindowIndex() {
        return delegate.getPreviousWindowIndex();
    }

    @Override
    public int getPreviousMediaItemIndex() {
        return delegate.getPreviousMediaItemIndex();
    }

    @Override
    @Nullable
    public MediaItem getCurrentMediaItem() {
        return delegate.getCurrentMediaItem();
    }

    @Override
    public int getMediaItemCount() {
        return delegate.getMediaItemCount();
    }

    @Override
    @NonNull
    public MediaItem getMediaItemAt(int index) {
        return delegate.getMediaItemAt(index);
    }

    @Override
    public long getDuration() {
        return delegate.getDuration();
    }

    @Override
    public long getCurrentPosition() {
        return delegate.getCurrentPosition();
    }

    @Override
    public long getBufferedPosition() {
        return delegate.getBufferedPosition();
    }

    @Override
    public int getBufferedPercentage() {
        return delegate.getBufferedPercentage();
    }

    @Override
    public long getTotalBufferedDuration() {
        return delegate.getTotalBufferedDuration();
    }

    @Override
    @SuppressWarnings("deprecation")
    public boolean isCurrentWindowDynamic() {
        return delegate.isCurrentWindowDynamic();
    }

    @Override
    public boolean isCurrentMediaItemDynamic() {
        return delegate.isCurrentMediaItemDynamic();
    }

    @Override
    @SuppressWarnings("deprecation")
    public boolean isCurrentWindowLive() {
        return delegate.isCurrentWindowLive();
    }

    @Override
    public boolean isCurrentMediaItemLive() {
        return delegate.isCurrentMediaItemLive();
    }

    @Override
    public long getCurrentLiveOffset() {
        return delegate.getCurrentLiveOffset();
    }

    @Override
    @SuppressWarnings("deprecation")
    public boolean isCurrentWindowSeekable() {
        return delegate.isCurrentWindowSeekable();
    }

    @Override
    public boolean isCurrentMediaItemSeekable() {
        return delegate.isCurrentMediaItemSeekable();
    }

    @Override
    public boolean isPlayingAd() {
        return delegate.isPlayingAd();
    }

    @Override
    public int getCurrentAdGroupIndex() {
        return delegate.getCurrentAdGroupIndex();
    }

    @Override
    public int getCurrentAdIndexInAdGroup() {
        return delegate.getCurrentAdIndexInAdGroup();
    }

    @Override
    public long getContentDuration() {
        return delegate.getContentDuration();
    }

    @Override
    public long getContentPosition() {
        return delegate.getContentPosition();
    }

    @Override
    public long getContentBufferedPosition() {
        return delegate.getContentBufferedPosition();
    }

    @Override
    @NonNull
    public AudioAttributes getAudioAttributes() {
        return delegate.getAudioAttributes();
    }

    @Override
    public int getAudioSessionId() {
        return delegate.getAudioSessionId();
    }

    @Override
    public void setVolume(float volume) {
        float clamped = Float.isFinite(volume) ? Math.max(0f, Math.min(1f, volume)) : 1.0f;
        this.targetVolume = clamped;
        hooks.onTargetVolumeChanged(clamped);
        if (!hooks.isVolumeRampActive()) {
            delegate.setVolume(clamped);
        }
    }

    @Override
    public float getVolume() {
        return targetVolume;
    }

    @Override
    public void mute() {
        this.targetVolume = 0f;
        hooks.onTargetVolumeChanged(0f);
        if (!hooks.isVolumeRampActive()) {
            delegate.mute();
        }
    }

    @Override
    public void unmute() {
        delegate.unmute();
        this.targetVolume = delegate.getVolume();
        hooks.onTargetVolumeChanged(this.targetVolume);
    }

    @Override
    public void clearVideoSurface() {
        delegate.clearVideoSurface();
    }

    @Override
    public void clearVideoSurface(@Nullable Surface surface) {
        delegate.clearVideoSurface(surface);
    }

    @Override
    public void setVideoSurface(@Nullable Surface surface) {
        delegate.setVideoSurface(surface);
    }

    @Override
    public void setVideoSurfaceHolder(@Nullable SurfaceHolder surfaceHolder) {
        delegate.setVideoSurfaceHolder(surfaceHolder);
    }

    @Override
    public void clearVideoSurfaceHolder(@Nullable SurfaceHolder surfaceHolder) {
        delegate.clearVideoSurfaceHolder(surfaceHolder);
    }

    @Override
    public void setVideoSurfaceView(@Nullable SurfaceView surfaceView) {
        delegate.setVideoSurfaceView(surfaceView);
    }

    @Override
    public void clearVideoSurfaceView(@Nullable SurfaceView surfaceView) {
        delegate.clearVideoSurfaceView(surfaceView);
    }

    @Override
    public void setVideoTextureView(@Nullable TextureView textureView) {
        delegate.setVideoTextureView(textureView);
    }

    @Override
    public void clearVideoTextureView(@Nullable TextureView textureView) {
        delegate.clearVideoTextureView(textureView);
    }

    @Override
    @NonNull
    public VideoSize getVideoSize() {
        return delegate.getVideoSize();
    }

    @Override
    @NonNull
    public Size getSurfaceSize() {
        return delegate.getSurfaceSize();
    }

    @Override
    @NonNull
    public CueGroup getCurrentCues() {
        return delegate.getCurrentCues();
    }

    @Override
    @NonNull
    public DeviceInfo getDeviceInfo() {
        return delegate.getDeviceInfo();
    }

    @Override
    public int getDeviceVolume() {
        return delegate.getDeviceVolume();
    }

    @Override
    public boolean isDeviceMuted() {
        return delegate.isDeviceMuted();
    }

    @Override
    @SuppressWarnings("deprecation")
    public void setDeviceVolume(int volume) {
        delegate.setDeviceVolume(volume);
    }

    @Override
    public void setDeviceVolume(int volume, int flags) {
        delegate.setDeviceVolume(volume, flags);
    }

    @Override
    @SuppressWarnings("deprecation")
    public void increaseDeviceVolume() {
        delegate.increaseDeviceVolume();
    }

    @Override
    public void increaseDeviceVolume(int flags) {
        delegate.increaseDeviceVolume(flags);
    }

    @Override
    @SuppressWarnings("deprecation")
    public void decreaseDeviceVolume() {
        delegate.decreaseDeviceVolume();
    }

    @Override
    public void decreaseDeviceVolume(int flags) {
        delegate.decreaseDeviceVolume(flags);
    }

    @Override
    @SuppressWarnings("deprecation")
    public void setDeviceMuted(boolean muted) {
        delegate.setDeviceMuted(muted);
    }

    @Override
    public void setDeviceMuted(boolean muted, int flags) {
        delegate.setDeviceMuted(muted, flags);
    }

    @Override
    public void setAudioAttributes(@NonNull AudioAttributes audioAttributes, boolean handleAudioFocus) {
        delegate.setAudioAttributes(audioAttributes, handleAudioFocus);
    }
}
