package com.rivibe.app.nativeaudio;

import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.media.audiofx.BassBoost;
import android.media.audiofx.LoudnessEnhancer;
import android.media.audiofx.PresetReverb;
import android.net.Uri;
import android.net.wifi.WifiManager;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.media3.common.AudioAttributes;
import androidx.media3.common.C;
import androidx.media3.common.MediaItem;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.PlaybackParameters;
import androidx.media3.common.Player;
import androidx.media3.common.Timeline;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DefaultDataSource;
import androidx.media3.datasource.ResolvingDataSource;
import androidx.media3.datasource.okhttp.OkHttpDataSource;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory;
import androidx.media3.exoplayer.source.ShuffleOrder;
import androidx.media3.session.MediaSession;
import androidx.media3.session.MediaSessionService;
import androidx.media3.session.SessionCommand;
import androidx.media3.session.SessionResult;
import com.google.common.util.concurrent.Futures;
import com.google.common.util.concurrent.ListenableFuture;
import com.rivibe.app.MainActivity;
import java.io.File;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;

/**
 * Background Media3 foreground service managing single-ExoPlayer gapless playback (0s)
 * and dual-ExoPlayer crossfade transitions (1..12s), live audio parameters, and LoudnessEnhancer.
 */
@OptIn(markerClass = UnstableApi.class)
public final class RiVibePlaybackService extends MediaSessionService {

    public static final String NATIVE_TRACK_SCHEME = "rivibe";
    public static final String ACTION_APPLY_AUDIO_CONFIG = "com.rivibe.app.APPLY_AUDIO_CONFIG";
    public static final SessionCommand APPLY_AUDIO_CONFIG_COMMAND =
            new SessionCommand(ACTION_APPLY_AUDIO_CONFIG, Bundle.EMPTY);

    private static final long MONITOR_INTERVAL_MS = 100L;
    private static final long RAMP_INTERVAL_MS = 16L;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final CrossfadeStateMachine crossfadeMachine = new CrossfadeStateMachine();

    private DataSource.Factory resolvingFactory;
    private AudioAttributes audioAttributes;

    private ExoPlayer primary;
    private ExoPlayer standby;
    @Nullable
    private IframeMedia3Player fallbackPlayer;
    private MutableDelegatingPlayer sessionPlayer;
    private MediaSession mediaSession;

    @Nullable
    private PowerManager.WakeLock fallbackWakeLock;
    @Nullable
    private WifiManager.WifiLock fallbackWifiLock;
    private String lastFallbackAttemptMediaId = "";
    private long lastFallbackAttemptElapsedMs = 0L;

    private volatile AudioQualityConfig.AudioEngineConfig currentConfig =
            AudioQualityConfig.AudioEngineConfig.defaults();

    private LoudnessSlot primaryLoudnessSlot = new LoudnessSlot();
    private LoudnessSlot standbyLoudnessSlot = new LoudnessSlot();
    private boolean monitorScheduled = false;
    private boolean rampScheduled = false;

    // Song-switch smooth volume fade state (single-player fallback: fade out -> wait -> swell in).
    private enum SwitchFadePhase { IDLE, FADING_OUT, WAITING_START, FADING_IN }
    private SwitchFadePhase switchFadePhase = SwitchFadePhase.IDLE;
    private long switchFadeStartElapsedMs = 0L;
    private long switchWaitStartElapsedMs = 0L;
    private long switchFadeLastClockMs = 0L;
    private long switchFadeLastPosMs = 0L;
    private long switchFadeHeardMs = 0L;
    private float switchFadeGain = 1.0f;
    private float switchFadeFromGain = 1.0f;
    @Nullable
    private Player switchOldDelegate = null;
    @Nullable
    private String switchOldMediaId = null;
    private int switchOldIndex = C.INDEX_UNSET;
    private long switchOldPositionMs = 0L;
    private boolean switchObservedTransition = false;
    @Nullable
    private Runnable pendingSwitchAction = null;
    private boolean switchFadeScheduled = false;

    // Mochy-style dual-player blend skip state (overlap outgoing & incoming ExoPlayers seamlessly).
    private enum BlendPhase { IDLE, WAITING_INCOMING, RAMPING }
    private BlendPhase blendPhase = BlendPhase.IDLE;
    private long blendWaitStartElapsedMs = 0L;
    private long blendLastClockMs = 0L;
    private long blendLastPosMs = 0L;
    private long blendHeardMs = 0L;
    private float blendStartOutGain = 1.0f;
    private float blendInGain = 0.0f;
    private float blendOutGain = 1.0f;
    private boolean blendScheduled = false;

    private interface PlayerLoader {
        void load(@NonNull ExoPlayer target);
    }

    @Nullable
    private TrackAudioAnalyzer trackAnalyzer;
    private SmartTempoAnalyzer.TrackTempoAnalysis outgoingAnalysis =
            SmartTempoAnalyzer.TrackTempoAnalysis.UNKNOWN;
    private SmartTempoAnalyzer.TrackTempoAnalysis incomingAnalysis =
            SmartTempoAnalyzer.TrackTempoAnalysis.UNKNOWN;
    private float crossfadeStartSpeed = 1.0f;
    private float lastAppliedStandbySpeed = 1.0f;
    private boolean standbyTrimApplied = false;
    private String lastAnalyzedPrimaryMediaId = "";

    private static final class LoudnessSlot {
        @Nullable
        private LoudnessEnhancer enhancer;
        @Nullable
        private BassBoost bassBoost;
        @Nullable
        private PresetReverb presetReverb;
        private int boundSessionId = C.AUDIO_SESSION_ID_UNSET;

        void apply(int sessionId, @NonNull AudioQualityConfig.AudioEngineConfig cfg) {
            boolean loudnessEnabled = cfg.loudnessNormalization;
            int bassBoostStrength = cfg.bassBoostStrength;
            int reverbPreset = cfg.reverbPreset;
            if (sessionId == C.AUDIO_SESSION_ID_UNSET || sessionId <= 0) {
                release();
                return;
            }
            if (boundSessionId != sessionId) {
                release();
                boundSessionId = sessionId;
            }

            if (loudnessEnabled && enhancer == null) {
                try {
                    enhancer = new LoudnessEnhancer(sessionId);
                } catch (RuntimeException ignored) {
                    enhancer = null;
                }
            }
            if (enhancer != null) {
                if (!loudnessEnabled) {
                    releaseEnhancer();
                } else {
                    try {
                        int gainMb = AudioQualityConfig.clampLoudnessGainMb(
                                AudioQualityConfig.MAX_LOUDNESS_GAIN_MB
                        );
                        enhancer.setTargetGain(gainMb);
                        enhancer.setEnabled(true);
                    } catch (RuntimeException ignored) {
                        // Some OEM HALs fail on effect updates; fail safely without stopping playback.
                    }
                }
            }

            int clampedBass = AudioQualityConfig.clampBassBoostStrength(bassBoostStrength);
            if (clampedBass > 0 && bassBoost == null) {
                try {
                    bassBoost = new BassBoost(0, sessionId);
                } catch (RuntimeException ignored) {
                    bassBoost = null;
                }
            }
            if (bassBoost != null) {
                if (clampedBass <= 0) {
                    releaseBassBoost();
                } else {
                    try {
                        bassBoost.setStrength((short) clampedBass);
                        bassBoost.setEnabled(true);
                    } catch (RuntimeException ignored) {}
                }
            }

            int clampedReverb = AudioQualityConfig.clampReverbPreset(reverbPreset);
            if (clampedReverb > 0 && presetReverb == null) {
                try {
                    presetReverb = new PresetReverb(0, sessionId);
                } catch (RuntimeException ignored) {
                    presetReverb = null;
                }
            }
            if (presetReverb != null) {
                if (clampedReverb <= 0) {
                    releasePresetReverb();
                } else {
                    try {
                        presetReverb.setPreset((short) clampedReverb);
                        presetReverb.setEnabled(true);
                    } catch (RuntimeException ignored) {}
                }
            }
        }

        private void releaseEnhancer() {
            if (enhancer != null) {
                try {
                    enhancer.setEnabled(false);
                } catch (RuntimeException ignored) {}
                try {
                    enhancer.release();
                } catch (RuntimeException ignored) {}
                enhancer = null;
            }
        }

        private void releaseBassBoost() {
            if (bassBoost != null) {
                try {
                    bassBoost.setEnabled(false);
                } catch (RuntimeException ignored) {}
                try {
                    bassBoost.release();
                } catch (RuntimeException ignored) {}
                bassBoost = null;
            }
        }

        private void releasePresetReverb() {
            if (presetReverb != null) {
                try {
                    presetReverb.setEnabled(false);
                } catch (RuntimeException ignored) {}
                try {
                    presetReverb.release();
                } catch (RuntimeException ignored) {}
                presetReverb = null;
            }
        }

        void release() {
            releaseEnhancer();
            releaseBassBoost();
            releasePresetReverb();
            boundSessionId = C.AUDIO_SESSION_ID_UNSET;
        }
    }

    private final NativeStreamRegistry.AudioConfigChangeListener registryConfigListener =
            config -> mainHandler.post(() -> applyAudioConfigLive(config));

    private final Player.Listener primaryListener = new Player.Listener() {
        @Override
        public void onAudioSessionIdChanged(int audioSessionId) {
            NativeStreamRegistry.getInstance().setActiveAudioSessionId(audioSessionId);
            primaryLoudnessSlot.apply(audioSessionId, currentConfig);
        }

        @Override
        public void onIsPlayingChanged(boolean isPlaying) {
            if (isPlaying && currentConfig.crossfadeSec > 0) {
                scheduleMonitor();
            }
        }

        @Override
        public void onPlaybackStateChanged(int playbackState) {
            if (playbackState == Player.STATE_ENDED && crossfadeMachine.isCrossfading()) {
                completeCrossfadeHandoff(false);
            } else if (playbackState == Player.STATE_READY && primary != null && primary.isPlaying()) {
                maybeAnalyzePrimary();
                scheduleMonitor();
            }
        }

        @Override
        public void onPlayWhenReadyChanged(boolean playWhenReady, int reason) {
            if (!playWhenReady
                    && reason != Player.PLAY_WHEN_READY_CHANGE_REASON_END_OF_MEDIA_ITEM
                    && !crossfadeMachine.isIdle()) {
                cancelCrossfade(false);
            }
        }

        @Override
        public void onMediaItemTransition(@Nullable MediaItem mediaItem, int reason) {
            if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO) {
                if (crossfadeMachine.isCrossfading()) {
                    completeCrossfadeHandoff(true);
                    return;
                }
                if (crossfadeMachine.isPreparing()) {
                    cancelCrossfade(false);
                }
            }
            if (mediaItem == null || !mediaItem.mediaId.equals(lastAnalyzedPrimaryMediaId)) {
                outgoingAnalysis = SmartTempoAnalyzer.TrackTempoAnalysis.UNKNOWN;
                lastAnalyzedPrimaryMediaId = "";
            }
            maybeAnalyzePrimary();
            scheduleMonitor();
        }
    };

    private final Player.Listener standbyListener = new Player.Listener() {
        @Override
        public void onAudioSessionIdChanged(int audioSessionId) {
            standbyLoudnessSlot.apply(audioSessionId, currentConfig);
        }

        @Override
        public void onPlayerError(@NonNull PlaybackException error) {
            if (blendPhase != BlendPhase.IDLE) {
                if (standby != null) {
                    standby.setVolume(0f);
                    standby.pause();
                    standby.stop();
                    standby.clearMediaItems();
                    standbyLoudnessSlot.release();
                }
                return;
            }
            // Standby prebuffer error must not disrupt active primary playback; fall back cleanly.
            cancelCrossfade(false);
        }
    };

    private final Runnable monitorRunnable = new Runnable() {
        @Override
        public void run() {
            monitorScheduled = false;
            tickCrossfadeMonitor();
        }
    };

    private final Runnable rampRunnable = new Runnable() {
        @Override
        public void run() {
            rampScheduled = false;
            tickCrossfadeRamp();
        }
    };

    private final Runnable switchFadeRunnable = new Runnable() {
        @Override
        public void run() {
            switchFadeScheduled = false;
            tickSwitchFade();
        }
    };

    private final Runnable blendRunnable = new Runnable() {
        @Override
        public void run() {
            blendScheduled = false;
            tickBlend();
        }
    };

    private final IframeMedia3Player.HostCallbacks iframeHostCallbacks =
            new IframeMedia3Player.HostCallbacks() {
                @Override
                public void onFallbackPlayingStateChanged(boolean activelyPlaying) {
                    if (activelyPlaying) {
                        acquireFallbackWakeLocks();
                    } else {
                        releaseFallbackWakeLocks();
                    }
                }

                @Override
                public void onSwitchToExoPlayerRequested(
                        @NonNull List<MediaItem> queueItems,
                        int targetIndex,
                        long positionMs,
                        boolean playWhenReady,
                        int repeatMode,
                        float volume,
                        boolean autoTransition
                ) {
                    restorePrimaryExoPlayerWithQueue(
                            queueItems,
                            targetIndex,
                            positionMs,
                            playWhenReady,
                            repeatMode,
                            volume,
                            autoTransition
                    );
                }
            };

    private final MutableDelegatingPlayer.TransportHooks transportHooks =
            new MutableDelegatingPlayer.TransportHooks() {
                @Override
                public boolean isCrossfadeRamping() {
                    return crossfadeMachine.isCrossfading();
                }

                @Override
                public boolean isVolumeRampActive() {
                    return crossfadeMachine.isCrossfading()
                            || switchFadePhase != SwitchFadePhase.IDLE
                            || blendPhase != BlendPhase.IDLE;
                }

                @Override
                public boolean isSwitchFadingOut() {
                    return switchFadePhase == SwitchFadePhase.FADING_OUT;
                }

                @Override
                public boolean onDelegatePlayerError(
                        @NonNull Player failingDelegate,
                        @NonNull PlaybackException error
                ) {
                    if (failingDelegate == primary) {
                        if (blendPhase != BlendPhase.IDLE) {
                            cancelBlend(true);
                        }
                        if (crossfadeMachine.isIdle()) {
                            return tryActivateIframeFallback();
                        }
                    }
                    return false;
                }

                @Override
                public void onUserPauseOrStop() {
                    cancelSwitchFade(true);
                    cancelBlend(true);
                    cancelCrossfade(false);
                }

                @Override
                public void onSeekInitiated() {
                    cancelCrossfade(false);
                }

                @Override
                public void onMediaItemsReplaced() {
                    cancelBlend(true);
                    cancelCrossfade(false);
                    lastFallbackAttemptMediaId = "";
                    lastFallbackAttemptElapsedMs = 0L;
                    if (sessionPlayer != null
                            && fallbackPlayer != null
                            && sessionPlayer.getDelegate() == fallbackPlayer) {
                        boolean keepPlayWhenReady = fallbackPlayer.getPlayWhenReady();
                        int keepRepeatMode = fallbackPlayer.getRepeatMode();
                        releaseFallbackWakeLocks();
                        fallbackPlayer.deactivate();
                        if (primary != null) {
                            primary.setAudioAttributes(audioAttributes, true);
                            primary.setRepeatMode(keepRepeatMode);
                            primary.setPlayWhenReady(keepPlayWhenReady);
                            float restoredVol = SwitchFadeMath.resolveActiveVolume(
                                    switchFadePhase != SwitchFadePhase.IDLE,
                                    switchFadeGain,
                                    sessionPlayer.getTargetVolume()
                            );
                            primary.setVolume(restoredVol);
                            primaryLoudnessSlot.apply(primary.getAudioSessionId(), currentConfig);
                            sessionPlayer.restoreDelegateSilent(primary);
                        }
                    }
                }

                @Override
                public void onQueueTailModified() {
                    reconcileCrossfadeWithQueue();
                    if (primary != null
                            && primary.isPlaying()
                            && currentConfig.crossfadeSec > 0
                            && blendPhase == BlendPhase.IDLE) {
                        scheduleMonitor();
                    }
                }

                @Override
                public void onRepeatModeChanged(int repeatMode) {
                    if (repeatMode == Player.REPEAT_MODE_ONE) {
                        cancelCrossfade(false);
                    } else if (primary != null
                            && primary.isPlaying()
                            && currentConfig.crossfadeSec > 0
                            && blendPhase == BlendPhase.IDLE) {
                        scheduleMonitor();
                    }
                }

                @Override
                public void onTargetVolumeChanged(float volume) {
                    if (crossfadeMachine.isCrossfading()) {
                        tickCrossfadeRamp();
                    } else if (blendPhase != BlendPhase.IDLE && primary != null && standby != null) {
                        primary.setVolume(SwitchFadeMath.scaledVolume(blendInGain, volume));
                        standby.setVolume(SwitchFadeMath.scaledVolume(blendOutGain, volume));
                    } else if (switchFadePhase != SwitchFadePhase.IDLE && sessionPlayer != null) {
                        Player active = sessionPlayer.getDelegate();
                        active.setVolume(SwitchFadeMath.scaledVolume(switchFadeGain, volume));
                    }
                }

                @Override
                public boolean onSongSwitchRequested(@NonNull Runnable switchAction) {
                    return startSongSwitchFade(switchAction);
                }

                @Override
                public boolean onBlendToIndexRequested(int targetIndex, long positionMs) {
                    return startBlendToIndex(targetIndex, positionMs);
                }

                @Override
                public boolean onBlendToMediaItemsRequested(
                        @NonNull List<MediaItem> mediaItems,
                        int startIndex,
                        long startPositionMs
                ) {
                    return startBlendToMediaItems(mediaItems, startIndex, startPositionMs);
                }
            };

    @Override
    public void onCreate() {
        super.onCreate();

        NativeStreamRegistry registry = NativeStreamRegistry.getInstance();
        currentConfig = registry.getAudioConfig();
        OkHttpDataSource.Factory okHttpFactory =
                new OkHttpDataSource.Factory(registry.getMediaHttpClient());
        DataSource.Factory cachedHttpFactory =
                registry.buildCachedHttpDataSourceFactory(this, okHttpFactory);
        DefaultDataSource.Factory defaultFactory =
                new DefaultDataSource.Factory(this, cachedHttpFactory);

        resolvingFactory = new ResolvingDataSource.Factory(
                defaultFactory,
                dataSpec -> {
                    Uri uri = dataSpec.uri;
                    if (uri != null && NATIVE_TRACK_SCHEME.equals(uri.getScheme())) {
                        String videoId = uri.getLastPathSegment();
                        if (videoId == null || videoId.isEmpty()) {
                            throw new IOException("Missing videoId in native stream URI");
                        }
                        File cachedFile = registry
                                .getOfflineCacheManager(getApplicationContext())
                                .findCachedFileForKey(dataSpec.key, videoId);
                        if (cachedFile != null && cachedFile.exists() && cachedFile.length() > 0) {
                            return dataSpec.withUri(Uri.fromFile(cachedFile));
                        }
                        try {
                            String quality = registry.getAudioConfig().audioQuality;
                            InnertubeMusicClient.ResolvedStream resolved =
                                    registry.getInnertubeClient().resolveAudioStream(videoId, quality);
                            String cacheKey = registry.getInnertubeClient()
                                    .buildStreamCacheKey(videoId, quality);
                            return dataSpec.buildUpon()
                                    .setUri(Uri.parse(resolved.streamUrl))
                                    .setKey(cacheKey)
                                    .build();
                        } catch (IOException ioEx) {
                            throw ioEx;
                        } catch (Exception ex) {
                            throw new IOException(
                                    "Failed to resolve native YouTube Music stream: " + ex.getMessage(),
                                    ex
                            );
                        }
                    }
                    return dataSpec;
                }
        );

        audioAttributes = new AudioAttributes.Builder()
                .setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
                .build();

        primary = buildExoPlayer(true);
        primary.addListener(primaryListener);
        registry.setActiveAudioSessionId(primary.getAudioSessionId());
        primaryLoudnessSlot.apply(primary.getAudioSessionId(), currentConfig);
        trackAnalyzer = new TrackAudioAnalyzer(getApplicationContext());

        sessionPlayer = new MutableDelegatingPlayer(primary, transportHooks);

        Intent launchIntent = new Intent(this, MainActivity.class)
                .setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        PendingIntent sessionActivity = PendingIntent.getActivity(
                this,
                0,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE
        );

        MediaSession.Callback sessionCallback = new MediaSession.Callback() {
            @Override
            @NonNull
            public MediaSession.ConnectionResult onConnect(
                    @NonNull MediaSession session,
                    @NonNull MediaSession.ControllerInfo controller
            ) {
                MediaSession.ConnectionResult defaults =
                        MediaSession.Callback.super.onConnect(session, controller);
                return MediaSession.ConnectionResult.accept(
                        defaults.availableSessionCommands
                                .buildUpon()
                                .add(APPLY_AUDIO_CONFIG_COMMAND)
                                .build(),
                        defaults.availablePlayerCommands
                );
            }

            @Override
            @NonNull
            public ListenableFuture<SessionResult> onCustomCommand(
                    @NonNull MediaSession session,
                    @NonNull MediaSession.ControllerInfo controller,
                    @NonNull SessionCommand customCommand,
                    @NonNull Bundle args
            ) {
                if (ACTION_APPLY_AUDIO_CONFIG.equals(customCommand.customAction)) {
                    AudioQualityConfig.AudioEngineConfig cfg = AudioConfigBundle.fromBundle(args);
                    mainHandler.post(() -> applyAudioConfigLive(cfg));
                    return Futures.immediateFuture(new SessionResult(SessionResult.RESULT_SUCCESS));
                }
                return MediaSession.Callback.super.onCustomCommand(
                        session, controller, customCommand, args);
            }
        };

        mediaSession = new MediaSession.Builder(this, sessionPlayer)
                .setSessionActivity(sessionActivity)
                .setCallback(sessionCallback)
                .build();

        registry.setAudioConfigChangeListener(registryConfigListener);
        applyAudioConfigLive(currentConfig);
    }

    private ExoPlayer buildExoPlayer(boolean handleAudioFocus) {
        ExoPlayer exo = new ExoPlayer.Builder(this)
                .setMediaSourceFactory(new DefaultMediaSourceFactory(resolvingFactory))
                .setAudioAttributes(audioAttributes, handleAudioFocus)
                .setHandleAudioBecomingNoisy(true)
                .setWakeMode(C.WAKE_MODE_NETWORK)
                .build();
        exo.setSkipSilenceEnabled(currentConfig.skipSilence);
        exo.setPlaybackParameters(
                new PlaybackParameters(currentConfig.playbackSpeed, currentConfig.pitchRatio)
        );
        return exo;
    }

    private ExoPlayer ensureStandbyPlayer() {
        if (standby == null) {
            standby = buildExoPlayer(false);
            standby.addListener(standbyListener);
        }
        return standby;
    }

    private void applyAudioConfigLive(@NonNull AudioQualityConfig.AudioEngineConfig next) {
        AudioQualityConfig.AudioEngineConfig prev = this.currentConfig;
        boolean configChanged = !next.equals(prev);
        this.currentConfig = next;

        PlaybackParameters params = new PlaybackParameters(next.playbackSpeed, next.pitchRatio);
        boolean largeSpeedOrPitchShift =
                Math.abs(prev.playbackSpeed - next.playbackSpeed) >= 0.04f
                        || Math.abs(prev.pitchRatio - next.pitchRatio) >= 0.04f;
        boolean resetToNormalSpeedPitch =
                (Math.abs(next.playbackSpeed - 1.0f) < 0.001f && Math.abs(prev.playbackSpeed - 1.0f) >= 0.001f)
                        || (Math.abs(next.pitchRatio - 1.0f) < 0.001f && Math.abs(prev.pitchRatio - 1.0f) >= 0.001f);
        boolean effectTurnedOff =
                (prev.reverbPreset > 0 && next.reverbPreset <= 0)
                        || (prev.bassBoostStrength > 0 && next.bassBoostStrength <= 0);
        boolean shouldFlushAudioPipeline =
                configChanged && (largeSpeedOrPitchShift || resetToNormalSpeedPitch || effectTurnedOff);

        if (shouldFlushAudioPipeline && crossfadeMachine.isCrossfading()) {
            cancelCrossfade(false);
        }
        if (fallbackPlayer != null && fallbackPlayer.isActive()) {
            fallbackPlayer.setPlaybackParameters(params);
        }
        if (primary != null) {
            primary.setSkipSilenceEnabled(next.skipSilence);
            primary.setPlaybackParameters(params);
            primaryLoudnessSlot.apply(primary.getAudioSessionId(), next);
            // Flush queued SonicAudioProcessor + DefaultAudioSink buffers so preset resets
            // (especially returning to Original) take effect immediately rather than trailing 1-2s.
            if (shouldFlushAudioPipeline
                    && primary.isPlaying()
                    && primary.getPlaybackState() == Player.STATE_READY
                    && primary.isCurrentMediaItemSeekable()) {
                long posMs = primary.getCurrentPosition();
                if (posMs >= 0L) {
                    primary.seekTo(posMs);
                }
            }
        }
        if (standby != null) {
            standby.setSkipSilenceEnabled(next.skipSilence);
            standby.setPlaybackParameters(params);
            standbyLoudnessSlot.apply(standby.getAudioSessionId(), next);
        }

        if (next.crossfadeSec <= 0) {
            cancelCrossfade(blendPhase == BlendPhase.IDLE);
            outgoingAnalysis = SmartTempoAnalyzer.TrackTempoAnalysis.UNKNOWN;
            lastAnalyzedPrimaryMediaId = "";
            if (primary != null) {
                primary.setPauseAtEndOfMediaItems(false);
                if (!next.gapless) {
                    int currIdx = primary.getCurrentMediaItemIndex();
                    int count = primary.getMediaItemCount();
                    if (currIdx >= 0 && count > currIdx + 1) {
                        primary.removeMediaItems(currIdx + 1, count);
                    }
                }
            }
        } else {
            if (!next.smartCrossfade) {
                outgoingAnalysis = SmartTempoAnalyzer.TrackTempoAnalysis.UNKNOWN;
                incomingAnalysis = SmartTempoAnalyzer.TrackTempoAnalysis.UNKNOWN;
                crossfadeStartSpeed = next.playbackSpeed;
                lastAppliedStandbySpeed = next.playbackSpeed;
                lastAnalyzedPrimaryMediaId = "";
            } else {
                maybeAnalyzePrimary();
            }
            if (crossfadeMachine.shouldCancelForCrossfadeSetting(
                    next.crossfadeSec, prev.crossfadeSec)) {
                cancelCrossfade(false);
            }
            if (primary != null && primary.isPlaying()) {
                scheduleMonitor();
            }
        }
    }

    private void scheduleMonitor() {
        if (monitorScheduled || primary == null || currentConfig.crossfadeSec <= 0
                || blendPhase != BlendPhase.IDLE) {
            return;
        }
        if (!primary.isPlaying() && !crossfadeMachine.isCrossfading()) {
            return;
        }
        monitorScheduled = true;
        mainHandler.postDelayed(monitorRunnable, MONITOR_INTERVAL_MS);
    }

    private void scheduleRamp() {
        if (rampScheduled || !crossfadeMachine.isCrossfading()) {
            return;
        }
        rampScheduled = true;
        mainHandler.postDelayed(rampRunnable, RAMP_INTERVAL_MS);
    }

    private void tickCrossfadeMonitor() {
        if (primary == null || currentConfig.crossfadeSec <= 0 || !primary.isPlaying()
                || blendPhase != BlendPhase.IDLE) {
            return;
        }
        if (crossfadeMachine.isCrossfading()) {
            scheduleRamp();
            return;
        }

        boolean repeatOne = primary.getRepeatMode() == Player.REPEAT_MODE_ONE;
        int nextIdx = primary.getNextMediaItemIndex();
        boolean hasNext = nextIdx != C.INDEX_UNSET
                && nextIdx >= 0
                && nextIdx < primary.getMediaItemCount();
        MediaItem nextItem = hasNext ? primary.getMediaItemAt(nextIdx) : null;

        if (repeatOne || nextItem == null) {
            if (!crossfadeMachine.isIdle()) {
                cancelCrossfade(false);
            }
            return;
        }

        if (!crossfadeMachine.isIdle()
                && crossfadeMachine.shouldCancelForNextChange(nextItem.mediaId)) {
            cancelCrossfade(false);
        }

        long posMs = Math.max(0L, primary.getCurrentPosition());
        long durMs = primary.getDuration();
        if (durMs == C.TIME_UNSET || durMs <= 0L) {
            scheduleMonitor();
            return;
        }

        if (currentConfig.smartCrossfade && !outgoingAnalysis.isReliable()
                && outgoingAnalysis.trailingSilenceStartMs <= 0L) {
            maybeAnalyzePrimary();
        }
        long effectiveDurMs = currentConfig.smartCrossfade
                ? CrossfadeMath.effectiveDurationForOutroMs(durMs, outgoingAnalysis.trailingSilenceStartMs)
                : durMs;

        if (crossfadeMachine.isIdle()) {
            boolean shouldPrebuf = CrossfadeMath.shouldPrebuffer(
                    posMs, effectiveDurMs, currentConfig.crossfadeSec, repeatOne, true)
                    || (currentConfig.smartCrossfade
                            && effectiveDurMs < durMs
                            && posMs >= effectiveDurMs
                            && posMs < durMs - 250L);
            if (shouldPrebuf) {
                prepareStandbyForItem(nextItem);
            }
        }

        if (crossfadeMachine.isPreparing()) {
            boolean shouldStart = CrossfadeMath.shouldStartCrossfade(
                    posMs, effectiveDurMs, currentConfig.crossfadeSec, repeatOne, true)
                    || (currentConfig.smartCrossfade
                            && effectiveDurMs < durMs
                            && posMs >= effectiveDurMs
                            && posMs < durMs - 250L);
            if (shouldStart) {
                if (standby != null && standby.getPlaybackState() == Player.STATE_READY) {
                    long baseRemainingMs = posMs < effectiveDurMs
                            ? (effectiveDurMs - posMs)
                            : (durMs - posMs);
                    long remainingMs = Math.max(250L, baseRemainingMs);
                    long effectiveMediaFadeMs = Math.min(
                            CrossfadeMath.effectiveCrossfadeMs(durMs, currentConfig.crossfadeSec),
                            remainingMs
                    );
                    long effectiveWallFadeMs = CrossfadeMath.wallClockFadeMs(
                            effectiveMediaFadeMs,
                            currentConfig.playbackSpeed
                    );

                    if (currentConfig.smartCrossfade) {
                        SmartTempoAnalyzer.TrackTempoAnalysis cachedNext =
                                trackAnalyzer != null ? trackAnalyzer.getCached(nextItem) : null;
                        if (cachedNext != null) {
                            incomingAnalysis = cachedNext;
                        }
                        if (!standbyTrimApplied && incomingAnalysis.leadingSilenceEndMs > 0L) {
                            long inDur = standby.getDuration();
                            long safeTrim = CrossfadeMath.safeLeadingTrimMs(
                                    incomingAnalysis.leadingSilenceEndMs,
                                    inDur == C.TIME_UNSET ? 0L : inDur
                            );
                            if (safeTrim > 0L) {
                                standby.seekTo(safeTrim);
                                standbyTrimApplied = true;
                            }
                        }
                        crossfadeStartSpeed = CrossfadeMath.computeTempoMatchSpeed(
                                outgoingAnalysis.bpm,
                                outgoingAnalysis.confidence,
                                incomingAnalysis.bpm,
                                incomingAnalysis.confidence,
                                currentConfig.playbackSpeed
                        );
                    } else {
                        crossfadeStartSpeed = currentConfig.playbackSpeed;
                    }
                    standby.setPlaybackParameters(
                            new PlaybackParameters(crossfadeStartSpeed, currentConfig.pitchRatio)
                    );
                    lastAppliedStandbySpeed = crossfadeStartSpeed;

                    primary.setPauseAtEndOfMediaItems(true);
                    standby.setVolume(0f);
                    standby.setPlayWhenReady(true);
                    standby.play();
                    crossfadeMachine.beginCrossfade(SystemClock.elapsedRealtime(), effectiveWallFadeMs);
                    scheduleRamp();
                    return;
                }
            }
        }

        scheduleMonitor();
    }

    private void maybeAnalyzePrimary() {
        if (trackAnalyzer == null
                || primary == null
                || !currentConfig.smartCrossfade
                || currentConfig.crossfadeSec <= 0) {
            return;
        }
        MediaItem current = primary.getCurrentMediaItem();
        if (current == null || current.mediaId.isEmpty()) {
            return;
        }
        SmartTempoAnalyzer.TrackTempoAnalysis cached = trackAnalyzer.getCached(current);
        if (cached != null) {
            outgoingAnalysis = cached;
            lastAnalyzedPrimaryMediaId = current.mediaId;
            return;
        }
        lastAnalyzedPrimaryMediaId = current.mediaId;
        trackAnalyzer.analyzeAsync(current, currentConfig.audioQuality, (mediaId, analysis) -> {
            if (primary != null) {
                MediaItem active = primary.getCurrentMediaItem();
                if (active != null && mediaId.equals(active.mediaId)) {
                    outgoingAnalysis = analysis;
                }
            }
        });
    }

    private void prepareStandbyForItem(@NonNull MediaItem nextItem) {
        ExoPlayer target = ensureStandbyPlayer();
        target.setAudioAttributes(audioAttributes, false);
        target.setVolume(0f);
        target.setSkipSilenceEnabled(currentConfig.skipSilence);
        target.setPlaybackParameters(
                new PlaybackParameters(currentConfig.playbackSpeed, currentConfig.pitchRatio)
        );
        standbyLoudnessSlot.apply(target.getAudioSessionId(), currentConfig);
        target.setPlayWhenReady(false);

        SmartTempoAnalyzer.TrackTempoAnalysis cachedNext =
                (currentConfig.smartCrossfade && trackAnalyzer != null)
                        ? trackAnalyzer.getCached(nextItem)
                        : null;
        incomingAnalysis = cachedNext != null
                ? cachedNext
                : SmartTempoAnalyzer.TrackTempoAnalysis.UNKNOWN;
        long initialTrimMs = currentConfig.smartCrossfade
                ? CrossfadeMath.safeLeadingTrimMs(incomingAnalysis.leadingSilenceEndMs, 0L)
                : 0L;
        standbyTrimApplied = initialTrimMs > 0L;
        crossfadeStartSpeed = currentConfig.playbackSpeed;
        lastAppliedStandbySpeed = currentConfig.playbackSpeed;

        target.setMediaItem(nextItem, initialTrimMs);
        target.prepare();
        crossfadeMachine.beginPrepare(nextItem.mediaId);

        if (currentConfig.smartCrossfade && trackAnalyzer != null && cachedNext == null) {
            trackAnalyzer.analyzeAsync(nextItem, currentConfig.audioQuality, (mediaId, analysis) -> {
                if (!crossfadeMachine.isPreparing()
                        || !mediaId.equals(crossfadeMachine.getPreparedNextMediaId())) {
                    return;
                }
                incomingAnalysis = analysis;
                if (!standbyTrimApplied && standby != null && analysis.leadingSilenceEndMs > 0L) {
                    long inDur = standby.getDuration();
                    long safeTrim = CrossfadeMath.safeLeadingTrimMs(
                            analysis.leadingSilenceEndMs,
                            inDur == C.TIME_UNSET ? 0L : inDur
                    );
                    if (safeTrim > 0L) {
                        standby.seekTo(safeTrim);
                        standbyTrimApplied = true;
                    }
                }
            });
        }
    }

    private void tickCrossfadeRamp() {
        if (!crossfadeMachine.isCrossfading() || primary == null || standby == null) {
            return;
        }

        long elapsed = SystemClock.elapsedRealtime() - crossfadeMachine.getFadeStartElapsedMs();
        double progress = CrossfadeMath.computeProgress(elapsed, crossfadeMachine.getEffectiveFadeMs());
        float masterVol = sessionPlayer != null ? sessionPlayer.getTargetVolume() : 1.0f;

        primary.setVolume(CrossfadeMath.equalPowerFadeOut(progress, masterVol));
        standby.setVolume(CrossfadeMath.equalPowerFadeIn(progress, masterVol));

        if (currentConfig.smartCrossfade
                && Math.abs(crossfadeStartSpeed - currentConfig.playbackSpeed) >= 0.005f) {
            float targetSpeed = CrossfadeMath.interpolatePlaybackSpeed(
                    progress,
                    crossfadeStartSpeed,
                    currentConfig.playbackSpeed
            );
            if (Math.abs(targetSpeed - lastAppliedStandbySpeed) >= 0.005f || progress >= 1.0) {
                standby.setPlaybackParameters(
                        new PlaybackParameters(targetSpeed, currentConfig.pitchRatio)
                );
                lastAppliedStandbySpeed = targetSpeed;
            }
        }

        long durMs = primary.getDuration();
        long posMs = primary.getCurrentPosition();
        boolean primaryEnded = primary.getPlaybackState() == Player.STATE_ENDED
                || (!primary.getPlayWhenReady()
                        && durMs != C.TIME_UNSET
                        && durMs > 0L
                        && posMs >= durMs - 250L);

        if (progress >= 1.0 || primaryEnded) {
            completeCrossfadeHandoff(false);
            return;
        }
        scheduleRamp();
    }

    private void completeCrossfadeHandoff(boolean primaryAlreadyAdvanced) {
        mainHandler.removeCallbacks(rampRunnable);
        rampScheduled = false;

        if (primary == null || standby == null || sessionPlayer == null) {
            crossfadeMachine.cancel();
            return;
        }

        List<MediaItem> beforeItems = new ArrayList<>();
        List<MediaItem> remainingItems = new ArrayList<>();
        int incomingIdx = primaryAlreadyAdvanced
                ? primary.getCurrentMediaItemIndex()
                : primary.getNextMediaItemIndex();
        int count = primary.getMediaItemCount();
        if (incomingIdx != C.INDEX_UNSET && incomingIdx >= 0 && incomingIdx < count) {
            for (int i = 0; i < incomingIdx; i++) {
                beforeItems.add(primary.getMediaItemAt(i));
            }
            for (int i = incomingIdx + 1; i < count; i++) {
                remainingItems.add(primary.getMediaItemAt(i));
            }
        }

        ExoPlayer oldPrimary = primary;
        ExoPlayer newPrimary = standby;
        int inheritedRepeatMode = oldPrimary.getRepeatMode();
        float masterVol = sessionPlayer.getTargetVolume();

        oldPrimary.removeListener(primaryListener);
        newPrimary.removeListener(standbyListener);

        // Release focus and halt old primary BEFORE promoting new primary to audio focus.
        oldPrimary.setAudioAttributes(audioAttributes, false);
        oldPrimary.setPauseAtEndOfMediaItems(false);
        oldPrimary.pause();
        oldPrimary.stop();
        oldPrimary.clearMediaItems();
        primaryLoudnessSlot.release();

        LoudnessSlot tempSlot = primaryLoudnessSlot;
        primaryLoudnessSlot = standbyLoudnessSlot;
        standbyLoudnessSlot = tempSlot;

        newPrimary.setVolume(masterVol);
        newPrimary.setAudioAttributes(audioAttributes, true);
        newPrimary.setPauseAtEndOfMediaItems(false);
        newPrimary.setSkipSilenceEnabled(currentConfig.skipSilence);
        newPrimary.setPlaybackParameters(
                new PlaybackParameters(currentConfig.playbackSpeed, currentConfig.pitchRatio)
        );
        newPrimary.setRepeatMode(inheritedRepeatMode);
        if (!beforeItems.isEmpty()) {
            newPrimary.addMediaItems(0, beforeItems);
        }
        if (!remainingItems.isEmpty()) {
            newPrimary.addMediaItems(remainingItems);
        }

        int newSessionId = newPrimary.getAudioSessionId();
        NativeStreamRegistry.getInstance().setActiveAudioSessionId(newSessionId);
        primaryLoudnessSlot.apply(newSessionId, currentConfig);

        primary = newPrimary;
        standby = oldPrimary;
        primary.addListener(primaryListener);
        standby.addListener(standbyListener);

        outgoingAnalysis = incomingAnalysis;
        incomingAnalysis = SmartTempoAnalyzer.TrackTempoAnalysis.UNKNOWN;
        crossfadeStartSpeed = currentConfig.playbackSpeed;
        lastAppliedStandbySpeed = currentConfig.playbackSpeed;
        standbyTrimApplied = false;
        MediaItem promoted = primary.getCurrentMediaItem();
        lastAnalyzedPrimaryMediaId = (promoted != null && outgoingAnalysis.isReliable())
                ? promoted.mediaId
                : "";

        crossfadeMachine.completeHandoff();
        sessionPlayer.swapDelegate(primary, true);

        if (currentConfig.crossfadeSec > 0 && primary.isPlaying()) {
            maybeAnalyzePrimary();
            scheduleMonitor();
        }
    }

    private void reconcileCrossfadeWithQueue() {
        if (primary == null || crossfadeMachine.isIdle()) {
            return;
        }
        int nextIdx = primary.getNextMediaItemIndex();
        String currentNextId = (nextIdx != C.INDEX_UNSET
                && nextIdx >= 0
                && nextIdx < primary.getMediaItemCount())
                ? primary.getMediaItemAt(nextIdx).mediaId
                : null;
        if (crossfadeMachine.shouldCancelForNextChange(currentNextId)) {
            cancelCrossfade(false);
        }
    }

    private void cancelCrossfade(boolean releaseStandby) {
        mainHandler.removeCallbacks(rampRunnable);
        rampScheduled = false;
        crossfadeMachine.cancel();
        incomingAnalysis = SmartTempoAnalyzer.TrackTempoAnalysis.UNKNOWN;
        crossfadeStartSpeed = currentConfig.playbackSpeed;
        lastAppliedStandbySpeed = currentConfig.playbackSpeed;
        standbyTrimApplied = false;

        if (primary != null) {
            primary.setPauseAtEndOfMediaItems(false);
            float masterVol = sessionPlayer != null ? sessionPlayer.getTargetVolume() : 1.0f;
            primary.setVolume(masterVol);
        }
        if (standby != null) {
            standby.pause();
            standby.stop();
            standby.clearMediaItems();
            standbyLoudnessSlot.release();
            if (releaseStandby) {
                standby.removeListener(standbyListener);
                standby.release();
                standby = null;
            }
        }
        if (!releaseStandby && primary != null && currentConfig.crossfadeSec > 0 && primary.isPlaying()) {
            scheduleMonitor();
        }
    }

    private boolean startSongSwitchFade(@NonNull Runnable switchAction) {
        if (sessionPlayer == null) {
            return false;
        }
        Player active = sessionPlayer.getDelegate();
        if (!SwitchFadeMath.shouldStartFade(
                switchFadePhase == SwitchFadePhase.IDLE,
                crossfadeMachine.isCrossfading(),
                active.getPlayWhenReady(),
                active.isPlaying()
        )) {
            return false;
        }
        // Rapid second press mid-fade or while waiting executes immediately and swells cleanly.
        if (SwitchFadeMath.shouldExecuteImmediatelyOnSwitch(
                switchFadePhase == SwitchFadePhase.FADING_OUT,
                switchFadePhase == SwitchFadePhase.WAITING_START
        )) {
            mainHandler.removeCallbacks(switchFadeRunnable);
            switchFadeScheduled = false;
            pendingSwitchAction = null;
            executeSwitchAndWaitStart(switchAction);
            return true;
        }

        float fromGain = switchFadePhase == SwitchFadePhase.IDLE ? 1.0f : switchFadeGain;
        cancelSwitchFade(false);
        MediaItem currItem = active.getCurrentMediaItem();
        switchOldDelegate = active;
        switchOldMediaId = currItem != null ? currItem.mediaId : null;
        switchOldIndex = active.getCurrentMediaItemIndex();
        switchOldPositionMs = Math.max(0L, active.getCurrentPosition());
        switchObservedTransition = false;
        switchFadeFromGain = fromGain;
        switchFadeGain = fromGain;
        switchFadeStartElapsedMs = SystemClock.elapsedRealtime();
        pendingSwitchAction = switchAction;
        switchFadePhase = SwitchFadePhase.FADING_OUT;
        scheduleSwitchFade();
        return true;
    }

    private void executeSwitchAndWaitStart(@NonNull Runnable switchAction) {
        if (sessionPlayer == null) {
            cancelSwitchFade(true);
            switchAction.run();
            return;
        }
        Player beforeSwitch = sessionPlayer.getDelegate();
        MediaItem currItem = beforeSwitch.getCurrentMediaItem();
        switchOldDelegate = beforeSwitch;
        switchOldMediaId = currItem != null ? currItem.mediaId : null;
        switchOldIndex = beforeSwitch.getCurrentMediaItemIndex();
        switchOldPositionMs = Math.max(0L, beforeSwitch.getCurrentPosition());
        switchObservedTransition = false;
        switchFadeGain = 0.0f;
        beforeSwitch.setVolume(0.0f);
        switchFadePhase = SwitchFadePhase.WAITING_START;
        switchWaitStartElapsedMs = SystemClock.elapsedRealtime();
        switchAction.run();

        Player afterSwitch = sessionPlayer.getDelegate();
        afterSwitch.setVolume(0.0f);
        if (afterSwitch.getPlaybackState() == Player.STATE_IDLE) {
            afterSwitch.prepare();
        }
        if (afterSwitch.getPlayWhenReady()) {
            afterSwitch.play();
        }
        scheduleSwitchFade();
    }

    private void scheduleSwitchFade() {
        if (switchFadeScheduled || switchFadePhase == SwitchFadePhase.IDLE) {
            return;
        }
        switchFadeScheduled = true;
        mainHandler.postDelayed(switchFadeRunnable, SwitchFadeMath.FRAME_MS);
    }

    private void tickSwitchFade() {
        if (sessionPlayer == null || crossfadeMachine.isCrossfading()) {
            cancelSwitchFade(true);
            return;
        }
        Player active = sessionPlayer.getDelegate();
        long now = SystemClock.elapsedRealtime();
        float masterVol = sessionPlayer.getTargetVolume();

        if (switchFadePhase == SwitchFadePhase.FADING_OUT) {
            double progress = SwitchFadeMath.computeProgress(
                    now - switchFadeStartElapsedMs,
                    SwitchFadeMath.DEFAULT_OUT_MS
            );
            switchFadeGain = SwitchFadeMath.fadeOutGain(progress, switchFadeFromGain);
            active.setVolume(SwitchFadeMath.scaledVolume(switchFadeGain, masterVol));
            if (progress >= 1.0) {
                Runnable action = pendingSwitchAction;
                pendingSwitchAction = null;
                if (action != null) {
                    executeSwitchAndWaitStart(action);
                } else {
                    cancelSwitchFade(true);
                }
                return;
            }
            scheduleSwitchFade();
            return;
        }

        if (switchFadePhase == SwitchFadePhase.WAITING_START) {
            long waited = now - switchWaitStartElapsedMs;
            int playbackState = active.getPlaybackState();
            MediaItem curr = active.getCurrentMediaItem();
            String currId = curr != null ? curr.mediaId : null;
            if (active != switchOldDelegate
                    || active.getCurrentMediaItemIndex() != switchOldIndex
                    || (currId != null && !currId.equals(switchOldMediaId))
                    || playbackState == Player.STATE_BUFFERING
                    || (switchOldPositionMs > 1_200L && active.getCurrentPosition() < 1_000L)) {
                switchObservedTransition = true;
            }
            boolean switchedAndAudible = switchObservedTransition
                    && playbackState == Player.STATE_READY
                    && active.isPlaying();
            if (switchedAndAudible || waited >= SwitchFadeMath.START_WAIT_MS) {
                switchFadePhase = SwitchFadePhase.FADING_IN;
                switchFadeFromGain = 0.0f;
                switchFadeGain = 0.0f;
                switchFadeHeardMs = 0L;
                switchFadeLastClockMs = now;
                switchFadeLastPosMs = Math.max(0L, active.getCurrentPosition());
                switchFadeStartElapsedMs = now;
            } else {
                active.setVolume(0.0f);
            }
            scheduleSwitchFade();
            return;
        }

        if (switchFadePhase == SwitchFadePhase.FADING_IN) {
            long pos = Math.max(0L, active.getCurrentPosition());
            long wallMs = Math.max(0L, now - switchFadeLastClockMs);
            long movedMs = pos - switchFadeLastPosMs;
            float speed = active.getPlaybackParameters().speed;
            switchFadeHeardMs = SwitchFadeMath.advanceHeardMs(
                    switchFadeHeardMs,
                    movedMs,
                    wallMs,
                    speed,
                    active.isPlaying()
            );
            switchFadeLastClockMs = now;
            switchFadeLastPosMs = pos;
            double progress = SwitchFadeMath.computeProgress(
                    switchFadeHeardMs,
                    SwitchFadeMath.DEFAULT_IN_MS
            );
            switchFadeGain = SwitchFadeMath.fadeInGain(progress, switchFadeFromGain);
            active.setVolume(SwitchFadeMath.scaledVolume(switchFadeGain, masterVol));
            if (progress >= 1.0) {
                cancelSwitchFade(true);
                return;
            }
            scheduleSwitchFade();
        }
    }

    private void cancelSwitchFade(boolean restoreVolume) {
        mainHandler.removeCallbacks(switchFadeRunnable);
        switchFadeScheduled = false;
        pendingSwitchAction = null;
        switchOldDelegate = null;
        switchOldMediaId = null;
        switchOldIndex = C.INDEX_UNSET;
        switchOldPositionMs = 0L;
        switchObservedTransition = false;
        switchFadeHeardMs = 0L;
        switchFadeLastClockMs = 0L;
        switchFadeLastPosMs = 0L;
        switchFadePhase = SwitchFadePhase.IDLE;
        switchFadeGain = 1.0f;
        switchFadeFromGain = 1.0f;
        if (restoreVolume
                && sessionPlayer != null
                && !crossfadeMachine.isCrossfading()
                && blendPhase == BlendPhase.IDLE) {
            float masterVol = sessionPlayer.getTargetVolume();
            sessionPlayer.getDelegate().setVolume(masterVol);
        }
    }

    private boolean startBlendToIndex(int targetIndex, long targetPositionMs) {
        if (sessionPlayer == null || primary == null || sessionPlayer.getDelegate() != primary) {
            return false;
        }
        boolean audible = blendPhase != BlendPhase.IDLE || primary.isPlaying();
        if (!SwitchFadeMath.shouldStartBlendSkip(
                true,
                crossfadeMachine.isCrossfading(),
                primary.getPlayWhenReady(),
                audible
        )) {
            return false;
        }
        int count = primary.getMediaItemCount();
        if (targetIndex < 0 || targetIndex >= count) {
            return false;
        }
        long safePos = Math.max(0L, targetPositionMs);
        if (blendPhase == BlendPhase.WAITING_INCOMING && standby != null) {
            // Previous target hasn't started playing yet while outgoing standby is still audible:
            // keep standby playing smoothly and retarget primary directly.
            primary.setVolume(0.0f);
            primary.seekTo(targetIndex, safePos);
            primary.setPlayWhenReady(true);
            primary.prepare();
            primary.play();
            blendWaitStartElapsedMs = SystemClock.elapsedRealtime();
            blendLastClockMs = blendWaitStartElapsedMs;
            blendLastPosMs = safePos;
            sessionPlayer.swapDelegate(primary, false);
            return true;
        }

        List<MediaItem> snapshot = new ArrayList<>(count);
        for (int i = 0; i < count; i++) {
            snapshot.add(primary.getMediaItemAt(i));
        }
        ExoPlayer sourceOrderPlayer = primary;
        boolean keepShuffle = sourceOrderPlayer.getShuffleModeEnabled();
        return performBlendSwap(target -> {
            target.setMediaItems(snapshot);
            if (keepShuffle) {
                copyPlayOrder(sourceOrderPlayer, target);
            }
            target.seekTo(targetIndex, safePos);
        });
    }

    private boolean startBlendToMediaItems(
            @NonNull List<MediaItem> mediaItems,
            int startIndex,
            long startPositionMs
    ) {
        if (sessionPlayer == null
                || primary == null
                || sessionPlayer.getDelegate() != primary
                || mediaItems.isEmpty()) {
            return false;
        }
        boolean audible = blendPhase != BlendPhase.IDLE || primary.isPlaying();
        if (!SwitchFadeMath.shouldStartBlendSkip(
                true,
                crossfadeMachine.isCrossfading(),
                primary.getPlayWhenReady(),
                audible
        )) {
            return false;
        }
        int safeIdx = Math.max(0, Math.min(startIndex, mediaItems.size() - 1));
        long safePos = Math.max(0L, startPositionMs);
        if (blendPhase == BlendPhase.WAITING_INCOMING && standby != null) {
            primary.setVolume(0.0f);
            primary.setMediaItems(mediaItems, safeIdx, safePos);
            primary.setPlayWhenReady(true);
            primary.prepare();
            primary.play();
            blendWaitStartElapsedMs = SystemClock.elapsedRealtime();
            blendLastClockMs = blendWaitStartElapsedMs;
            blendLastPosMs = safePos;
            sessionPlayer.swapDelegate(primary, false);
            return true;
        }
        return performBlendSwap(target -> target.setMediaItems(mediaItems, safeIdx, safePos));
    }

    private boolean performBlendSwap(@NonNull PlayerLoader loader) {
        if (sessionPlayer == null || primary == null) {
            return false;
        }
        cancelSwitchFade(false);
        crossfadeMachine.cancel();
        mainHandler.removeCallbacks(monitorRunnable);
        monitorScheduled = false;

        float startOutGain = 1.0f;
        if (blendPhase == BlendPhase.RAMPING) {
            startOutGain = Math.max(0.05f, blendInGain);
            if (standby != null) {
                standby.setVolume(0.0f);
                standby.pause();
                standby.stop();
                standby.clearMediaItems();
                standbyLoudnessSlot.release();
            }
        }
        mainHandler.removeCallbacks(blendRunnable);
        blendScheduled = false;

        ExoPlayer oldPrimary = primary;
        ExoPlayer newPrimary = ensureStandbyPlayer();
        int inheritedRepeatMode = oldPrimary.getRepeatMode();
        boolean inheritedShuffle = oldPrimary.getShuffleModeEnabled();
        PlaybackParameters inheritedParams = oldPrimary.getPlaybackParameters();
        float masterVol = sessionPlayer.getTargetVolume();

        newPrimary.setAudioAttributes(audioAttributes, false);
        newPrimary.setVolume(0.0f);
        newPrimary.setPauseAtEndOfMediaItems(false);
        newPrimary.setSkipSilenceEnabled(currentConfig.skipSilence);
        newPrimary.setPlaybackParameters(inheritedParams);
        newPrimary.setRepeatMode(inheritedRepeatMode);
        newPrimary.setShuffleModeEnabled(inheritedShuffle);
        loader.load(newPrimary);

        oldPrimary.removeListener(primaryListener);
        newPrimary.removeListener(standbyListener);

        oldPrimary.setAudioAttributes(audioAttributes, false);
        oldPrimary.setPauseAtEndOfMediaItems(true);
        oldPrimary.setVolume(SwitchFadeMath.scaledVolume(startOutGain, masterVol));

        LoudnessSlot tmpSlot = primaryLoudnessSlot;
        primaryLoudnessSlot = standbyLoudnessSlot;
        standbyLoudnessSlot = tmpSlot;

        primary = newPrimary;
        standby = oldPrimary;
        primary.addListener(primaryListener);
        standby.addListener(standbyListener);

        outgoingAnalysis = SmartTempoAnalyzer.TrackTempoAnalysis.UNKNOWN;
        incomingAnalysis = SmartTempoAnalyzer.TrackTempoAnalysis.UNKNOWN;
        lastAnalyzedPrimaryMediaId = "";
        lastFallbackAttemptMediaId = "";
        lastFallbackAttemptElapsedMs = 0L;

        primary.setVolume(0.0f);
        primary.setAudioAttributes(audioAttributes, true);
        primary.setPlayWhenReady(true);
        primary.prepare();
        primary.play();

        int newSessionId = primary.getAudioSessionId();
        NativeStreamRegistry.getInstance().setActiveAudioSessionId(newSessionId);
        primaryLoudnessSlot.apply(newSessionId, currentConfig);

        blendStartOutGain = startOutGain;
        blendInGain = 0.0f;
        blendOutGain = startOutGain;
        blendHeardMs = 0L;
        blendWaitStartElapsedMs = SystemClock.elapsedRealtime();
        blendLastClockMs = blendWaitStartElapsedMs;
        blendLastPosMs = Math.max(0L, primary.getCurrentPosition());
        blendPhase = BlendPhase.WAITING_INCOMING;

        sessionPlayer.swapDelegate(primary, false);
        scheduleBlend();
        return true;
    }

    private static void copyPlayOrder(@NonNull ExoPlayer from, @NonNull ExoPlayer to) {
        Timeline timeline = from.getCurrentTimeline();
        int count = to.getMediaItemCount();
        if (timeline.isEmpty() || timeline.getWindowCount() != count || count <= 0) {
            return;
        }
        int[] order = new int[count];
        int filled = 0;
        int idx = timeline.getFirstWindowIndex(true);
        while (idx != C.INDEX_UNSET && filled < count) {
            order[filled++] = idx;
            idx = timeline.getNextWindowIndex(idx, Player.REPEAT_MODE_OFF, true);
        }
        if (filled == count) {
            to.setShuffleOrder(new ShuffleOrder.DefaultShuffleOrder(order, System.currentTimeMillis()));
        }
    }

    private void scheduleBlend() {
        if (blendScheduled || blendPhase == BlendPhase.IDLE) {
            return;
        }
        blendScheduled = true;
        mainHandler.postDelayed(blendRunnable, SwitchFadeMath.FRAME_MS);
    }

    private void tickBlend() {
        if (sessionPlayer == null
                || primary == null
                || standby == null
                || sessionPlayer.getDelegate() != primary
                || crossfadeMachine.isCrossfading()) {
            cancelBlend(true);
            return;
        }

        long now = SystemClock.elapsedRealtime();
        float masterVol = sessionPlayer.getTargetVolume();

        if (!primary.getPlayWhenReady()) {
            if (standby.getPlayWhenReady()) {
                standby.pause();
            }
            blendLastClockMs = now;
            scheduleBlend();
            return;
        }

        if (blendPhase == BlendPhase.WAITING_INCOMING) {
            primary.setVolume(0.0f);
            standby.setVolume(SwitchFadeMath.scaledVolume(blendStartOutGain, masterVol));
            if (primary.isPlaying()) {
                blendPhase = BlendPhase.RAMPING;
                blendHeardMs = 0L;
                blendLastClockMs = now;
                blendLastPosMs = Math.max(0L, primary.getCurrentPosition());
            } else if (now - blendWaitStartElapsedMs >= SwitchFadeMath.START_WAIT_MS) {
                cancelBlend(true);
                return;
            }
            scheduleBlend();
            return;
        }

        if (blendPhase == BlendPhase.RAMPING) {
            long pos = Math.max(0L, primary.getCurrentPosition());
            long wallMs = Math.max(0L, now - blendLastClockMs);
            long movedMs = pos - blendLastPosMs;
            float speed = primary.getPlaybackParameters().speed;
            blendHeardMs = SwitchFadeMath.advanceHeardMs(
                    blendHeardMs,
                    movedMs,
                    wallMs,
                    speed,
                    primary.isPlaying()
            );
            blendLastClockMs = now;
            blendLastPosMs = pos;

            double progress = SwitchFadeMath.computeProgress(
                    blendHeardMs,
                    SwitchFadeMath.DEFAULT_BLEND_MS
            );
            blendInGain = SwitchFadeMath.blendInGain(progress);
            blendOutGain = SwitchFadeMath.blendOutGain(progress, blendStartOutGain);
            primary.setVolume(SwitchFadeMath.scaledVolume(blendInGain, masterVol));
            standby.setVolume(SwitchFadeMath.scaledVolume(blendOutGain, masterVol));

            if (progress >= 1.0) {
                cancelBlend(true);
                return;
            }
            scheduleBlend();
        }
    }

    private void cancelBlend(boolean stopStandby) {
        mainHandler.removeCallbacks(blendRunnable);
        blendScheduled = false;
        blendPhase = BlendPhase.IDLE;
        blendInGain = 1.0f;
        blendOutGain = 0.0f;
        blendStartOutGain = 1.0f;
        blendHeardMs = 0L;
        blendLastClockMs = 0L;
        blendLastPosMs = 0L;

        if (stopStandby && standby != null) {
            standby.setVolume(0.0f);
            standby.setPauseAtEndOfMediaItems(false);
            standby.pause();
            standby.stop();
            standby.clearMediaItems();
            standbyLoudnessSlot.release();
        }
        if (primary != null
                && sessionPlayer != null
                && sessionPlayer.getDelegate() == primary
                && crossfadeMachine.isIdle()
                && switchFadePhase == SwitchFadePhase.IDLE) {
            primary.setVolume(sessionPlayer.getTargetVolume());
            if (currentConfig.crossfadeSec > 0 && primary.isPlaying()) {
                maybeAnalyzePrimary();
                scheduleMonitor();
            }
        }
    }

    @NonNull
    private IframeMedia3Player ensureFallbackPlayer() {
        if (fallbackPlayer == null) {
            fallbackPlayer = new IframeMedia3Player(
                    getApplicationContext(),
                    Looper.getMainLooper(),
                    YouTubeIframeEngine.getInstance(getApplicationContext()),
                    iframeHostCallbacks
            );
        }
        return fallbackPlayer;
    }

    private boolean tryActivateIframeFallback() {
        if (primary == null || sessionPlayer == null) return false;
        int count = primary.getMediaItemCount();
        int currIdx = primary.getCurrentMediaItemIndex();
        if (count == 0 || currIdx < 0 || currIdx >= count) return false;

        MediaItem currItem = primary.getCurrentMediaItem();
        if (currItem == null) return false;
        String videoId = IframeMedia3Player.extractVideoId(currItem);
        if (videoId.isEmpty()) return false;

        long now = SystemClock.elapsedRealtime();
        if (currItem.mediaId.equals(lastFallbackAttemptMediaId)
                && (now - lastFallbackAttemptElapsedMs) < 5000L) {
            return false;
        }
        lastFallbackAttemptMediaId = currItem.mediaId;
        lastFallbackAttemptElapsedMs = now;

        List<MediaItem> snapshotItems = new ArrayList<>(count);
        for (int i = 0; i < count; i++) {
            snapshotItems.add(primary.getMediaItemAt(i));
        }
        long posMs = Math.max(0L, primary.getCurrentPosition());
        boolean shouldPlay = primary.getPlayWhenReady();
        int repMode = primary.getRepeatMode();
        float vol = SwitchFadeMath.resolveActiveVolume(
                switchFadePhase != SwitchFadePhase.IDLE,
                switchFadeGain,
                sessionPlayer.getTargetVolume()
        );

        sessionPlayer.setSuppressingErrorChanged(true);
        try {
            IframeMedia3Player fallback = ensureFallbackPlayer();
            fallback.activateAndPlay(
                    snapshotItems,
                    currIdx,
                    posMs,
                    shouldPlay,
                    repMode,
                    vol,
                    new PlaybackParameters(currentConfig.playbackSpeed, currentConfig.pitchRatio),
                    audioAttributes
            );
            sessionPlayer.swapDelegate(fallback, false);

            primary.setAudioAttributes(audioAttributes, false);
            primary.setPauseAtEndOfMediaItems(false);
            primary.pause();
            primary.stop();
            primary.clearMediaItems();
            primaryLoudnessSlot.release();
            return true;
        } finally {
            sessionPlayer.setSuppressingErrorChanged(false);
        }
    }

    private void restorePrimaryExoPlayerWithQueue(
            @NonNull List<MediaItem> queueItems,
            int targetIndex,
            long positionMs,
            boolean playWhenReady,
            int repeatMode,
            float volume,
            boolean autoTransition
    ) {
        releaseFallbackWakeLocks();
        if (!autoTransition) {
            lastFallbackAttemptMediaId = "";
            lastFallbackAttemptElapsedMs = 0L;
        }
        if (primary == null || sessionPlayer == null || queueItems.isEmpty()) return;

        int safeIdx = Math.max(0, Math.min(targetIndex, queueItems.size() - 1));
        long safePos = Math.max(0L, positionMs);

        primary.setAudioAttributes(audioAttributes, true);
        float masterVol = sessionPlayer.getTargetVolume();
        float effectiveVol = SwitchFadeMath.resolveActiveVolume(
                switchFadePhase != SwitchFadePhase.IDLE,
                switchFadeGain,
                masterVol
        );
        primary.setVolume(effectiveVol);
        primary.setSkipSilenceEnabled(currentConfig.skipSilence);
        primary.setPlaybackParameters(
                new PlaybackParameters(currentConfig.playbackSpeed, currentConfig.pitchRatio)
        );
        primary.setRepeatMode(repeatMode);
        primary.setPlayWhenReady(playWhenReady);
        primary.setMediaItems(queueItems, safeIdx, safePos);
        primary.prepare();
        if (playWhenReady) {
            primary.play();
        }
        primaryLoudnessSlot.apply(primary.getAudioSessionId(), currentConfig);
        sessionPlayer.swapDelegate(primary, autoTransition);
        if (currentConfig.crossfadeSec > 0 && playWhenReady) {
            scheduleMonitor();
        }
    }

    private void acquireFallbackWakeLocks() {
        try {
            if (fallbackWakeLock == null) {
                PowerManager pm = (PowerManager) getSystemService(Context.POWER_SERVICE);
                if (pm != null) {
                    fallbackWakeLock = pm.newWakeLock(
                            PowerManager.PARTIAL_WAKE_LOCK,
                            "rivibe:IframeAudioWakeLock"
                    );
                    fallbackWakeLock.setReferenceCounted(false);
                }
            }
            if (fallbackWakeLock != null && !fallbackWakeLock.isHeld()) {
                fallbackWakeLock.acquire(4 * 60 * 60 * 1000L);
            }
        } catch (RuntimeException ignored) {}

        try {
            if (fallbackWifiLock == null) {
                WifiManager wm = (WifiManager) getApplicationContext().getSystemService(Context.WIFI_SERVICE);
                if (wm != null) {
                    fallbackWifiLock = wm.createWifiLock(
                            WifiManager.WIFI_MODE_FULL_HIGH_PERF,
                            "rivibe:IframeWifiLock"
                    );
                    fallbackWifiLock.setReferenceCounted(false);
                }
            }
            if (fallbackWifiLock != null && !fallbackWifiLock.isHeld()) {
                fallbackWifiLock.acquire();
            }
        } catch (RuntimeException ignored) {}
    }

    private void releaseFallbackWakeLocks() {
        try {
            if (fallbackWakeLock != null && fallbackWakeLock.isHeld()) {
                fallbackWakeLock.release();
            }
        } catch (RuntimeException ignored) {}
        try {
            if (fallbackWifiLock != null && fallbackWifiLock.isHeld()) {
                fallbackWifiLock.release();
            }
        } catch (RuntimeException ignored) {}
    }

    @Override
    public MediaSession onGetSession(@NonNull MediaSession.ControllerInfo controllerInfo) {
        return mediaSession;
    }

    @Override
    public void onTaskRemoved(Intent rootIntent) {
        Player active = sessionPlayer != null ? sessionPlayer : primary;
        if (active == null
                || !active.getPlayWhenReady()
                || active.getMediaItemCount() == 0
                || active.getPlaybackState() == Player.STATE_ENDED) {
            stopSelf();
        }
    }

    @Override
    public void onDestroy() {
        releaseFallbackWakeLocks();
        NativeStreamRegistry.getInstance().setAudioConfigChangeListener(null);
        mainHandler.removeCallbacks(monitorRunnable);
        mainHandler.removeCallbacks(rampRunnable);
        mainHandler.removeCallbacks(switchFadeRunnable);
        mainHandler.removeCallbacks(blendRunnable);
        monitorScheduled = false;
        rampScheduled = false;
        switchFadeScheduled = false;
        blendScheduled = false;
        pendingSwitchAction = null;
        switchFadePhase = SwitchFadePhase.IDLE;
        blendPhase = BlendPhase.IDLE;

        primaryLoudnessSlot.release();
        standbyLoudnessSlot.release();
        if (trackAnalyzer != null) {
            trackAnalyzer.shutdown();
            trackAnalyzer = null;
        }

        if (mediaSession != null) {
            mediaSession.release();
            mediaSession = null;
        }
        if (fallbackPlayer != null) {
            fallbackPlayer.release();
            fallbackPlayer = null;
        }
        YouTubeIframeEngine.getInstance(getApplicationContext()).release();
        if (standby != null) {
            standby.removeListener(standbyListener);
            standby.release();
            standby = null;
        }
        if (primary != null) {
            primary.removeListener(primaryListener);
            primary.release();
            primary = null;
        }
        NativeStreamRegistry.getInstance().setActiveAudioSessionId(0);
        super.onDestroy();
    }
}
