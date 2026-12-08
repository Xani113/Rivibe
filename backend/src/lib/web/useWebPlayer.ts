'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import type { CloudPlaylist, CloudTrack, UserPublic } from '@/lib/types';

export type RepeatMode = 'off' | 'all' | 'one';

export interface SyncedLyricLine {
  timeSec: number;
  text: string;
}

export interface WebLyricsState {
  lyrics: string | null;
  syncedLines: SyncedLyricLine[];
  loading: boolean;
}

interface BeforeInstallPromptEvent extends Event {
  prompt: () => Promise<void>;
  userChoice: Promise<{ outcome: 'accepted' | 'dismissed' }>;
}

interface YtPlayerInstance {
  loadVideoById?: (vid: string) => void;
  playVideo?: () => void;
  pauseVideo?: () => void;
  seekTo?: (sec: number, allowSeekAhead?: boolean) => void;
  setVolume?: (vol: number) => void;
  setPlaybackRate?: (rate: number) => void;
  getCurrentTime?: () => number;
  getDuration?: () => number;
  destroy?: () => void;
}

declare global {
  interface Window {
    YT?: {
      Player: new (
        el: HTMLElement | string,
        opts: {
          height?: string;
          width?: string;
          videoId?: string;
          playerVars?: Record<string, unknown>;
          events?: {
            onReady?: (e: { target: YtPlayerInstance }) => void;
            onStateChange?: (e: { data: number; target: YtPlayerInstance }) => void;
            onError?: () => void;
          };
        },
      ) => YtPlayerInstance;
    };
    onYouTubeIframeAPIReady?: () => void;
  }
}

export function formatTime(sec: number): string {
  if (!Number.isFinite(sec) || sec <= 0) return '0:00';
  const total = Math.floor(sec);
  const mins = Math.floor(total / 60);
  const secs = total % 60;
  return `${mins}:${secs.toString().padStart(2, '0')}`;
}

export function useWebPlayer() {
  const audioRef = useRef<HTMLAudioElement | null>(null);
  const ytContainerRef = useRef<HTMLDivElement | null>(null);
  const ytPlayerRef = useRef<YtPlayerInstance | null>(null);
  const playSeqRef = useRef(0);
  const radioGenRef = useRef(0);
  const queueSessionIdRef = useRef<string | null>(null);
  const radioContinuationRef = useRef<string | null>(null);
  const radioEndpointRef = useRef<{ videoId?: string; playlistId?: string; params?: string } | null>(null);
  const radioExtendInFlightRef = useRef(false);
  const queueRef = useRef<CloudTrack[]>([]);
  const queueIndexRef = useRef(0);
  const trackStartedMsRef = useRef(0);
  const maxPositionRef = useRef(0);
  const nextTrackRef = useRef<(userSkipped?: boolean) => Promise<void>>(async () => {});

  const [homeTracks, setHomeTracks] = useState<CloudTrack[]>([]);
  const [recentTracks, setRecentTracks] = useState<CloudTrack[]>([]);
  const [relatedTracks, setRelatedTracks] = useState<CloudTrack[]>([]);
  const [autoplayTrackIds, setAutoplayTrackIds] = useState<Set<string>>(() => new Set());
  const [queueContextLabel, setQueueContextLabel] = useState<string>('Up Next');
  const [activeMood, setActiveMood] = useState<string>('All');
  const [loadingHome, setLoadingHome] = useState(true);
  const [queue, setQueueState] = useState<CloudTrack[]>([]);
  const [queueIndex, setQueueIndexState] = useState(0);

  const setQueue = useCallback((updater: CloudTrack[] | ((prev: CloudTrack[]) => CloudTrack[])) => {
    setQueueState((prev) => {
      const next = typeof updater === 'function' ? updater(prev) : updater;
      queueRef.current = next;
      return next;
    });
  }, []);

  const setQueueIndex = useCallback((nextIdx: number) => {
    queueIndexRef.current = nextIdx;
    setQueueIndexState(nextIdx);
  }, []);
  const [isPlaying, setIsPlaying] = useState(false);
  const [isLoadingStream, setIsLoadingStream] = useState(false);
  const [playbackMode, setPlaybackMode] = useState<'audio' | 'youtube_embed'>('audio');
  const [currentTime, setCurrentTime] = useState(0);
  const [duration, setDuration] = useState(0);
  const [volume, setVolumeState] = useState(0.9);
  const [playbackRate, setPlaybackRateState] = useState(1.0);
  const [repeatMode, setRepeatMode] = useState<RepeatMode>('off');
  const [shuffle, setShuffle] = useState(false);
  const [autoplay, setAutoplay] = useState(true);
  const [notice, setNotice] = useState<string | null>(null);

  const [user, setUser] = useState<UserPublic | null>(null);
  const [likedTracks, setLikedTracks] = useState<CloudTrack[]>([]);
  const [playlists, setPlaylists] = useState<CloudPlaylist[]>([]);
  const [lyricsState, setLyricsState] = useState<WebLyricsState>({
    lyrics: null,
    syncedLines: [],
    loading: false,
  });

  const [installPrompt, setInstallPrompt] = useState<BeforeInstallPromptEvent | null>(null);
  const [isIosSafariTip, setIsIosSafariTip] = useState(false);

  const [jamRoom, setJamRoom] = useState<{ code: string; hostSecret: string; hostName: string } | null>(null);

  const currentTrack = queue[queueIndex] ?? null;

  // Register network-only Service Worker & install prompt hooks
  useEffect(() => {
    if (typeof window === 'undefined') return;
    if ('serviceWorker' in navigator) {
      navigator.serviceWorker.register('/sw.js').catch(() => {});
    }

    const ua = navigator.userAgent;
    const isIos = /iPad|iPhone|iPod/.test(ua);
    const isStandalone =
      window.matchMedia('(display-mode: standalone)').matches ||
      (navigator as unknown as { standalone?: boolean }).standalone === true;
    if (isIos && !isStandalone) {
      setIsIosSafariTip(true);
    }

    const onBeforeInstall = (e: Event) => {
      e.preventDefault();
      setInstallPrompt(e as BeforeInstallPromptEvent);
    };
    window.addEventListener('beforeinstallprompt', onBeforeInstall);
    return () => window.removeEventListener('beforeinstallprompt', onBeforeInstall);
  }, []);

  // Load initial home catalog + restore authenticated cloud session
  const refreshUserAndLibrary = useCallback(async () => {
    try {
      const meRes = await fetch('/api/auth/me', { cache: 'no-store' });
      if (!meRes.ok) {
        setUser(null);
        return;
      }
      const meData = (await meRes.json()) as { user?: UserPublic };
      if (!meData.user) {
        setUser(null);
        return;
      }
      setUser(meData.user);

      const libRes = await fetch('/api/library', { cache: 'no-store' });
      if (libRes.ok) {
        const libData = (await libRes.json()) as {
          snapshot?: { likedTracks?: CloudTrack[] } | null;
          playlists?: CloudPlaylist[];
        };
        setLikedTracks(libData.snapshot?.likedTracks ?? []);
        setPlaylists(libData.playlists ?? []);
      }
    } catch {
      // Offline / network transient error ignored cleanly
    }
  }, []);

  useEffect(() => {
    void (async () => {
      try {
        const res = await fetch('/api/catalog/search?limit=24', { cache: 'no-store' });
        if (res.ok) {
          const json = (await res.json()) as { tracks?: CloudTrack[] };
          setHomeTracks(json.tracks ?? []);
        }
      } finally {
        setLoadingHome(false);
      }
    })();
    void refreshUserAndLibrary();
  }, [refreshUserAndLibrary]);

  const destroyYtFallback = useCallback(() => {
    if (ytPlayerRef.current?.destroy) {
      try {
        ytPlayerRef.current.destroy();
      } catch {}
    }
    ytPlayerRef.current = null;
  }, []);

  const loadLyrics = useCallback(async (track: CloudTrack) => {
    setLyricsState({ lyrics: null, syncedLines: [], loading: true });
    try {
      const res = await fetch(
        `/api/lyrics?artist=${encodeURIComponent(track.artist)}&title=${encodeURIComponent(track.title)}`,
        { cache: 'no-store' },
      );
      if (!res.ok) {
        setLyricsState({ lyrics: null, syncedLines: [], loading: false });
        return;
      }
      const data = (await res.json()) as {
        lyrics?: string | null;
        syncedLines?: SyncedLyricLine[];
      };
      setLyricsState({
        lyrics: data.lyrics ?? null,
        syncedLines: data.syncedLines ?? [],
        loading: false,
      });
    } catch {
      setLyricsState({ lyrics: null, syncedLines: [], loading: false });
    }
  }, []);

  const submitRlFeedback = useCallback(
    async (track: CloudTrack, opts: { completed: boolean; explicitlySkipped: boolean }) => {
      const sid = queueSessionIdRef.current;
      if (!sid) return;
      const elapsedSec = Math.max(
        (Date.now() - trackStartedMsRef.current) / 1000,
        maxPositionRef.current,
      );
      try {
        const res = await fetch('/api/queue/feedback', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            sessionId: sid,
            trackId: track.id,
            listenedSec: Math.max(0, Math.min(86400, Number(elapsedSec.toFixed(1)))),
            completed: opts.completed,
            explicitlySkipped: opts.explicitlySkipped,
          }),
        });
        if (res.ok && opts.explicitlySkipped && elapsedSec < 30 && autoplay) {
          const updated = (await res.json()) as { autoplayQueue?: CloudTrack[] };
          if (updated.autoplayQueue && updated.autoplayQueue.length > 0) {
            setQueue((prev) => {
              const idx = prev.findIndex((t) => t.id === track.id);
              const keepHead = idx >= 0 ? prev.slice(0, idx + 1) : prev;
              const existingIds = new Set(keepHead.map((t) => t.id));
              const freshTail = updated.autoplayQueue!
                .filter((t) => !existingIds.has(t.id))
                .map((t) => ({ ...t, source: t.source || 'catalog' }));
              return [...keepHead, ...freshTail];
            });
          }
        }
      } catch {}
    },
    [autoplay],
  );

  const fetchYoutubeMusicRadioTracks = useCallback(
    async (
      seedTrack: CloudTrack,
      opts: {
        gen: number;
        replaceTail?: boolean;
        useContinuation?: boolean;
        includeRelated?: boolean;
      },
    ): Promise<CloudTrack[]> => {
      try {
        const excludeVideoIds = queueRef.current
          .map((t) => t.youtubeVideoId)
          .filter((v): v is string => Boolean(v))
          .slice(-40);

        const endpoint = opts.useContinuation ? radioEndpointRef.current : null;
        const continuation = opts.useContinuation ? radioContinuationRef.current : null;

        const res = await fetch('/api/queue/radio', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            videoId: endpoint?.videoId ?? seedTrack.youtubeVideoId ?? null,
            playlistId: endpoint?.playlistId ?? null,
            params: endpoint?.params ?? null,
            continuation,
            title: seedTrack.title,
            artist: seedTrack.artist,
            excludeVideoIds,
            includeRelated: opts.includeRelated ?? true,
            limit: 30,
          }),
        });
        if (!res.ok) return [];
        const data = (await res.json()) as {
          tracks?: CloudTrack[];
          relatedTracks?: CloudTrack[];
          continuation?: string | null;
          endpoint?: { videoId?: string; playlistId?: string; params?: string };
        };
        if (opts.gen !== radioGenRef.current) return [];

        if (data.endpoint) {
          radioEndpointRef.current = data.endpoint;
        }
        radioContinuationRef.current = data.continuation ?? null;

        if (opts.includeRelated && Array.isArray(data.relatedTracks) && data.relatedTracks.length > 0) {
          setRelatedTracks(data.relatedTracks);
        }

        const incoming = data.tracks ?? [];
        if (incoming.length === 0) return [];

        let updatedSnapshot: CloudTrack[] = queueRef.current;
        setQueue((prev) => {
          const anchorIdx = Math.max(0, Math.min(queueIndexRef.current, prev.length - 1));
          const keepHead = opts.replaceTail && prev.length > 0 ? prev.slice(0, anchorIdx + 1) : prev;
          const seenIds = new Set(keepHead.map((t) => t.id));
          const seenVids = new Set(
            keepHead.map((t) => t.youtubeVideoId).filter((v): v is string => Boolean(v)),
          );
          const additions = incoming.filter((t) => {
            if (seenIds.has(t.id)) return false;
            if (t.youtubeVideoId && seenVids.has(t.youtubeVideoId)) return false;
            seenIds.add(t.id);
            if (t.youtubeVideoId) seenVids.add(t.youtubeVideoId);
            return true;
          });
          setAutoplayTrackIds((prevIds) => {
            const nextIds = opts.replaceTail ? new Set<string>() : new Set(prevIds);
            for (const a of additions) nextIds.add(a.id);
            return nextIds;
          });
          updatedSnapshot = [...keepHead, ...additions];
          return updatedSnapshot;
        });
        return updatedSnapshot;
      } catch {
        return [];
      }
    },
    [setQueue],
  );

  const extendTailRadio = useCallback(
    async (seedTrack: CloudTrack): Promise<CloudTrack[]> => {
      if (!autoplay || radioExtendInFlightRef.current) return queueRef.current;
      radioExtendInFlightRef.current = true;
      const gen = radioGenRef.current;
      try {
        return await fetchYoutubeMusicRadioTracks(seedTrack, {
          gen,
          replaceTail: false,
          useContinuation: Boolean(radioContinuationRef.current),
          includeRelated: false,
        });
      } finally {
        radioExtendInFlightRef.current = false;
      }
    },
    [autoplay, fetchYoutubeMusicRadioTracks],
  );

  const loadRelatedForTrack = useCallback(async (track: CloudTrack, gen: number) => {
    try {
      const res = await fetch('/api/queue/radio', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          videoId: track.youtubeVideoId ?? null,
          title: track.title,
          artist: track.artist,
          includeRelated: true,
          limit: 16,
        }),
      });
      if (!res.ok || gen !== radioGenRef.current) return;
      const data = (await res.json()) as { relatedTracks?: CloudTrack[]; tracks?: CloudTrack[] };
      const rel = (data.relatedTracks && data.relatedTracks.length > 0)
        ? data.relatedTracks
        : (data.tracks ?? []).filter((t) => t.id !== track.id);
      setRelatedTracks(rel.slice(0, 20));
    } catch {
      // ignore transient offline error
    }
  }, []);

  const syncRlSession = useCallback(
    async (seedTrack: CloudTrack) => {
      if (!autoplay) return;
      try {
        const res = await fetch('/api/queue/seed', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            sessionId: queueSessionIdRef.current ?? undefined,
            seedTrackId: seedTrack.id,
            explicitQueueIds: [],
            windowSize: 20,
          }),
        });
        if (res.ok) {
          const data = (await res.json()) as { sessionId: string };
          queueSessionIdRef.current = data.sessionId;
        }
      } catch {}
    },
    [autoplay],
  );

  const startYoutubeFallback = useCallback(
    (videoId: string, seq: number, onEnded: () => void) => {
      const mount = () => {
        if (seq !== playSeqRef.current || !ytContainerRef.current || !window.YT?.Player) return;
        destroyYtFallback();
        const hostEl = document.createElement('div');
        ytContainerRef.current.innerHTML = '';
        ytContainerRef.current.appendChild(hostEl);
        ytPlayerRef.current = new window.YT.Player(hostEl, {
          height: '200',
          width: '200',
          videoId,
          playerVars: {
            autoplay: 1,
            playsinline: 1,
            controls: 0,
            disablekb: 1,
            fs: 0,
            iv_load_policy: 3,
            modestbranding: 1,
            rel: 0,
            origin: typeof window !== 'undefined' ? window.location.origin : undefined,
          },
          events: {
            onReady: (e) => {
              e.target.setVolume?.(Math.round(volume * 100));
              e.target.setPlaybackRate?.(playbackRate);
              e.target.playVideo?.();
              setIsPlaying(true);
              setIsLoadingStream(false);
            },
            onStateChange: (e) => {
              if (e.data === 1) {
                setIsPlaying(true);
                setIsLoadingStream(false);
                const d = e.target.getDuration?.() ?? 0;
                if (d > 0) setDuration(d);
              } else if (e.data === 5 && seq === playSeqRef.current) {
                e.target.playVideo?.();
              } else if (e.data === 2) {
                setIsPlaying(false);
              } else if (e.data === 0) {
                onEnded();
              }
            },
            onError: () => {
              setIsPlaying(false);
              setIsLoadingStream(false);
              setNotice('YouTube embed could not play this track in browser.');
            },
          },
        });
      };

      if (window.YT?.Player) {
        mount();
        return;
      }
      window.onYouTubeIframeAPIReady = mount;
      if (!document.getElementById('rivibe-yt-iframe-api')) {
        const tag = document.createElement('script');
        tag.id = 'rivibe-yt-iframe-api';
        tag.src = 'https://www.youtube.com/iframe_api';
        document.head.appendChild(tag);
      }
    },
    [destroyYtFallback, playbackRate, volume],
  );

  const playAtQueueIndex = useCallback(
    async (nextIdx: number, customQueue?: CloudTrack[], opts?: { skipRelatedFetch?: boolean }) => {
      const activeQueue = customQueue ?? queueRef.current;
      const target = activeQueue[nextIdx];
      if (!target) return;

      const seq = ++playSeqRef.current;
      trackStartedMsRef.current = Date.now();
      maxPositionRef.current = 0;

      setQueueIndex(nextIdx);
      setCurrentTime(0);
      setDuration(target.durationSec || 180);
      setIsLoadingStream(true);
      setNotice(null);
      setRecentTracks((prev) => [target, ...prev.filter((t) => t.id !== target.id)].slice(0, 12));
      void loadLyrics(target);
      if (!opts?.skipRelatedFetch) {
        void loadRelatedForTrack(target, radioGenRef.current);
      }

      const remaining = activeQueue.length - 1 - nextIdx;
      if (autoplay && repeatMode === 'off' && activeQueue.length > 1 && remaining <= 5) {
        void extendTailRadio(activeQueue[activeQueue.length - 1] ?? target);
      }

      const audio = audioRef.current;
      if (audio) {
        audio.pause();
      }
      destroyYtFallback();

      try {
        const res = await fetch('/api/stream/resolve', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            videoId: target.youtubeVideoId ?? null,
            audioUrl: target.audioUrl ?? null,
          }),
        });
        if (seq !== playSeqRef.current) return;
        const resolved = (await res.json()) as {
          mode: 'audio' | 'youtube_embed';
          streamUrl: string | null;
          videoId?: string;
        };

        if (resolved.mode === 'audio' && resolved.streamUrl && audio) {
          setPlaybackMode('audio');
          audio.src = resolved.streamUrl;
          audio.volume = volume;
          audio.playbackRate = playbackRate;
          await audio.play();
          if (seq !== playSeqRef.current) return;
          setIsPlaying(true);
          setIsLoadingStream(false);
        } else if (resolved.videoId ?? target.youtubeVideoId) {
          setPlaybackMode('youtube_embed');
          startYoutubeFallback(resolved.videoId ?? target.youtubeVideoId!, seq, () => {
            void nextTrackRef.current(false);
          });
        } else {
          setIsLoadingStream(false);
          setNotice(`No online audio stream available for "${target.title}".`);
        }
      } catch {
        if (seq === playSeqRef.current) {
          setIsLoadingStream(false);
          setIsPlaying(false);
          setNotice('Streaming failed. Check your connection.');
        }
      }
    },
    [
      autoplay,
      destroyYtFallback,
      extendTailRadio,
      loadLyrics,
      loadRelatedForTrack,
      playbackRate,
      repeatMode,
      setQueueIndex,
      startYoutubeFallback,
      volume,
    ],
  );

  const playTrack = useCallback(
    async (
      track: CloudTrack,
      contextTracks?: CloudTrack[],
      options?: { appendSimilar?: boolean; sourceLabel?: string },
    ) => {
      if (currentTrack && currentTrack.id !== track.id) {
        void submitRlFeedback(currentTrack, { completed: false, explicitlySkipped: true });
      }
      const appendSimilar =
        options?.appendSimilar ?? (!contextTracks || contextTracks.length <= 1);
      const gen = ++radioGenRef.current;
      radioContinuationRef.current = null;
      radioEndpointRef.current = track.youtubeVideoId ? { videoId: track.youtubeVideoId } : null;

      if (appendSimilar) {
        setAutoplayTrackIds(new Set());
        setQueueContextLabel(options?.sourceLabel ?? `Radio · ${track.title}`);
        const single = [track];
        setQueue(single);
        await playAtQueueIndex(0, single, { skipRelatedFetch: autoplay });
        if (autoplay) {
          void syncRlSession(track);
          void fetchYoutubeMusicRadioTracks(track, {
            gen,
            replaceTail: true,
            useContinuation: false,
            includeRelated: true,
          });
        }
        return;
      }

      const nextQ = contextTracks && contextTracks.length > 0 ? contextTracks : [track];
      const idx = Math.max(
        0,
        nextQ.findIndex((t) => t.id === track.id),
      );
      setAutoplayTrackIds(new Set());
      setQueueContextLabel(options?.sourceLabel ?? 'Up Next');
      setQueue(nextQ);
      await playAtQueueIndex(idx, nextQ);
      if (nextQ.length - 1 - idx <= 5 && autoplay) {
        void extendTailRadio(nextQ[nextQ.length - 1] ?? track);
      }
    },
    [
      autoplay,
      currentTrack,
      extendTailRadio,
      fetchYoutubeMusicRadioTracks,
      playAtQueueIndex,
      setQueue,
      submitRlFeedback,
      syncRlSession,
    ],
  );

  const startTrackRadio = useCallback(
    async (track: CloudTrack) => {
      await playTrack(track, undefined, {
        appendSimilar: true,
        sourceLabel: `Radio · ${track.title}`,
      });
      setNotice(`Started Radio from "${track.title}"`);
    },
    [playTrack],
  );

  const selectMood = useCallback(async (moodLabel: string) => {
    setActiveMood(moodLabel);
    setLoadingHome(true);
    try {
      const q = moodLabel === 'All' ? '' : `${moodLabel} music`;
      const endpoint = q
        ? `/api/catalog/search?q=${encodeURIComponent(q)}&limit=24`
        : '/api/catalog/search?limit=24';
      const res = await fetch(endpoint, { cache: 'no-store' });
      if (res.ok) {
        const json = (await res.json()) as { tracks?: CloudTrack[] };
        setHomeTracks(json.tracks ?? []);
      }
    } catch {
      // ignore transient offline error
    } finally {
      setLoadingHome(false);
    }
  }, []);

  const nextTrack = useCallback(
    async (userSkipped = false) => {
      const workingQueue = queueRef.current;
      const currIdx = queueIndexRef.current;
      if (workingQueue.length === 0) return;
      if (currentTrack) {
        void submitRlFeedback(currentTrack, {
          completed: !userSkipped,
          explicitlySkipped: userSkipped,
        });
      }
      if (!userSkipped && repeatMode === 'one') {
        await playAtQueueIndex(currIdx);
        return;
      }

      let nextIdx = shuffle && workingQueue.length > 1
        ? Math.floor(Math.random() * workingQueue.length)
        : currIdx + 1;

      if (nextIdx >= workingQueue.length) {
        if (repeatMode === 'all') {
          nextIdx = 0;
        } else if (autoplay && currentTrack) {
          const extended = await extendTailRadio(workingQueue[workingQueue.length - 1] ?? currentTrack);
          if (extended.length > workingQueue.length && nextIdx < extended.length) {
            await playAtQueueIndex(nextIdx, extended);
            return;
          }
          setIsPlaying(false);
          return;
        } else {
          setIsPlaying(false);
          return;
        }
      }
      await playAtQueueIndex(nextIdx, workingQueue);
    },
    [
      autoplay,
      currentTrack,
      extendTailRadio,
      playAtQueueIndex,
      repeatMode,
      shuffle,
      submitRlFeedback,
    ],
  );
  nextTrackRef.current = nextTrack;

  const removeFromQueue = useCallback(
    (index: number) => {
      const currIdx = queueIndexRef.current;
      if (index === currIdx || index < 0 || index >= queueRef.current.length) return;
      setQueue((prev) => prev.filter((_, idx) => idx !== index));
      if (index < currIdx) {
        setQueueIndex(currIdx - 1);
      }
    },
    [setQueue, setQueueIndex],
  );

  const prevTrack = useCallback(async () => {
    if (currentTime > 3) {
      if (playbackMode === 'audio' && audioRef.current) {
        audioRef.current.currentTime = 0;
      } else {
        ytPlayerRef.current?.seekTo?.(0, true);
      }
      setCurrentTime(0);
      return;
    }
    if (queue.length === 0) return;
    const prevIdx = queueIndex > 0 ? queueIndex - 1 : queue.length - 1;
    await playAtQueueIndex(prevIdx);
  }, [currentTime, playAtQueueIndex, playbackMode, queue.length, queueIndex]);

  const togglePlay = useCallback(async () => {
    if (!currentTrack) return;
    if (playbackMode === 'audio' && audioRef.current) {
      if (isPlaying) {
        audioRef.current.pause();
        setIsPlaying(false);
      } else {
        await audioRef.current.play();
        setIsPlaying(true);
      }
    } else if (playbackMode === 'youtube_embed' && ytPlayerRef.current) {
      if (isPlaying) {
        ytPlayerRef.current.pauseVideo?.();
        setIsPlaying(false);
      } else {
        ytPlayerRef.current.playVideo?.();
        setIsPlaying(true);
      }
    }
  }, [currentTrack, isPlaying, playbackMode]);

  const seekTo = useCallback(
    (sec: number) => {
      if (!Number.isFinite(sec)) return;
      const clamped = Math.max(0, Math.min(duration || 180, sec));
      setCurrentTime(clamped);
      if (playbackMode === 'audio' && audioRef.current) {
        audioRef.current.currentTime = clamped;
      } else {
        ytPlayerRef.current?.seekTo?.(clamped, true);
      }
    },
    [duration, playbackMode],
  );

  const setVolume = useCallback((nextVol: number) => {
    const clamped = Math.max(0, Math.min(1, nextVol));
    setVolumeState(clamped);
    if (audioRef.current) audioRef.current.volume = clamped;
    ytPlayerRef.current?.setVolume?.(Math.round(clamped * 100));
  }, []);

  const setPlaybackRate = useCallback((rate: number) => {
    setPlaybackRateState(rate);
    if (audioRef.current) audioRef.current.playbackRate = rate;
    ytPlayerRef.current?.setPlaybackRate?.(rate);
  }, []);

  const addToQueue = useCallback((track: CloudTrack) => {
    setQueue((prev) => {
      if (prev.length === 0) {
        void playTrack(track);
        return [track];
      }
      if (prev.some((t) => t.id === track.id)) return prev;
      return [...prev, track];
    });
    setNotice(`Added "${track.title}" to queue`);
  }, [playTrack]);

  // Poll YouTube IFrame time when active fallback
  useEffect(() => {
    if (playbackMode !== 'youtube_embed' || !isPlaying) return;
    const timer = window.setInterval(() => {
      const t = ytPlayerRef.current?.getCurrentTime?.();
      if (typeof t === 'number' && Number.isFinite(t)) {
        setCurrentTime(t);
        if (t > maxPositionRef.current) maxPositionRef.current = t;
      }
    }, 500);
    return () => window.clearInterval(timer);
  }, [isPlaying, playbackMode]);

  // Wire HTML5 Audio element events
  useEffect(() => {
    const audio = audioRef.current;
    if (!audio) return;

    const onTimeUpdate = () => {
      if (playbackMode !== 'audio') return;
      setCurrentTime(audio.currentTime);
      if (audio.currentTime > maxPositionRef.current) {
        maxPositionRef.current = audio.currentTime;
      }
    };
    const onLoadedMeta = () => {
      if (audio.duration && Number.isFinite(audio.duration)) {
        setDuration(audio.duration);
      }
    };
    const onEnded = () => {
      void nextTrack(false);
    };
    const onError = () => {
      if (currentTrack?.youtubeVideoId) {
        setPlaybackMode('youtube_embed');
        startYoutubeFallback(currentTrack.youtubeVideoId, playSeqRef.current, () => {
          void nextTrack(false);
        });
      } else {
        setIsPlaying(false);
        setIsLoadingStream(false);
        setNotice('Could not decode audio stream in this browser.');
      }
    };

    audio.addEventListener('timeupdate', onTimeUpdate);
    audio.addEventListener('loadedmetadata', onLoadedMeta);
    audio.addEventListener('ended', onEnded);
    audio.addEventListener('error', onError);
    return () => {
      audio.removeEventListener('timeupdate', onTimeUpdate);
      audio.removeEventListener('loadedmetadata', onLoadedMeta);
      audio.removeEventListener('ended', onEnded);
      audio.removeEventListener('error', onError);
    };
  }, [currentTrack, nextTrack, playbackMode, startYoutubeFallback]);

  // Wire iPhone Lock Screen & Laptop Hardware Media Keys via navigator.mediaSession
  useEffect(() => {
    if (typeof navigator === 'undefined' || !('mediaSession' in navigator) || !currentTrack) return;

    navigator.mediaSession.metadata = new MediaMetadata({
      title: currentTrack.title,
      artist: currentTrack.artist,
      album: currentTrack.album,
      artwork: currentTrack.artworkUrl
        ? [{ src: currentTrack.artworkUrl, sizes: '512x512', type: 'image/jpeg' }]
        : [],
    });
    navigator.mediaSession.playbackState = isPlaying ? 'playing' : 'paused';
    navigator.mediaSession.setActionHandler('play', () => void togglePlay());
    navigator.mediaSession.setActionHandler('pause', () => void togglePlay());
    navigator.mediaSession.setActionHandler('previoustrack', () => void prevTrack());
    navigator.mediaSession.setActionHandler('nexttrack', () => void nextTrack(true));
    navigator.mediaSession.setActionHandler('seekto', (details) => {
      if (typeof details.seekTime === 'number') seekTo(details.seekTime);
    });
  }, [currentTrack, isPlaying, nextTrack, prevTrack, seekTo, togglePlay]);

  const syncLibraryToCloud = useCallback(
    async (nextLiked: CloudTrack[], nextPlaylists: CloudPlaylist[]) => {
      if (!user) return;
      try {
        await fetch('/api/library', {
          method: 'PUT',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            displayName: user.displayName,
            genreWeights: {},
            artistWeights: {},
            moodWeights: {},
            likedTracks: nextLiked,
            dislikedTrackIds: [],
            recentTrackIds: [],
            seedArtists: [],
            preferredMood: 'all',
            playlists: nextPlaylists,
          }),
        });
      } catch {}
    },
    [user],
  );

  const toggleLike = useCallback(
    async (track: CloudTrack) => {
      const exists = likedTracks.some((t) => t.id === track.id);
      const nextLiked = exists
        ? likedTracks.filter((t) => t.id !== track.id)
        : [track, ...likedTracks];
      setLikedTracks(nextLiked);
      await syncLibraryToCloud(nextLiked, playlists);
    },
    [likedTracks, playlists, syncLibraryToCloud],
  );

  const createPlaylist = useCallback(
    async (name: string) => {
      const clean = name.trim();
      if (!clean) return;
      const pl: CloudPlaylist = {
        id: `pl-web-${Date.now()}`,
        name: clean,
        description: 'Created on RiVibe Web',
        coverUrl: '',
        tracks: [],
        createdAt: Date.now(),
      };
      const next = [pl, ...playlists];
      setPlaylists(next);
      await syncLibraryToCloud(likedTracks, next);
    },
    [likedTracks, playlists, syncLibraryToCloud],
  );

  const addTrackToPlaylist = useCallback(
    async (playlistId: string, track: CloudTrack) => {
      const next = playlists.map((p) => {
        if (p.id !== playlistId) return p;
        if (p.tracks.some((t) => t.id === track.id)) return p;
        return {
          ...p,
          coverUrl: p.coverUrl || track.artworkUrl,
          tracks: [...p.tracks, track],
        };
      });
      setPlaylists(next);
      await syncLibraryToCloud(likedTracks, next);
      setNotice(`Saved "${track.title}" to playlist`);
    },
    [likedTracks, playlists, syncLibraryToCloud],
  );

  // Host Jam polling when room active
  useEffect(() => {
    if (!jamRoom) return;
    const poll = async () => {
      try {
        await fetch(`/api/jam/${encodeURIComponent(jamRoom.code)}`, {
          method: 'PUT',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            hostSecret: jamRoom.hostSecret,
            currentTrack,
            queue: queue.slice(queueIndex, queueIndex + 15),
          }),
        });
        const res = await fetch(
          `/api/jam/${encodeURIComponent(jamRoom.code)}?consume=1&hostSecret=${encodeURIComponent(jamRoom.hostSecret)}`,
          { cache: 'no-store' },
        );
        if (res.ok) {
          const data = (await res.json()) as {
            consumedContributions?: Array<{ guestName: string; track: CloudTrack }>;
          };
          const additions = data.consumedContributions ?? [];
          if (additions.length > 0) {
            for (const item of additions) {
              addToQueue(item.track);
            }
            setNotice(`${additions[0]!.guestName} queued ${additions.length} song(s) in Jam`);
          }
        }
      } catch {}
    };
    const timer = window.setInterval(() => void poll(), 4000);
    return () => window.clearInterval(timer);
  }, [addToQueue, currentTrack, jamRoom, queue, queueIndex]);

  const startJamHost = useCallback(async () => {
    try {
      const hostName = user?.displayName ?? 'RiVibe Web Host';
      const res = await fetch('/api/jam', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          hostName,
          currentTrack,
          queue: queue.slice(queueIndex, queueIndex + 15),
        }),
      });
      if (!res.ok) return;
      const data = (await res.json()) as {
        hostSecret: string;
        session: { code: string; hostName: string };
      };
      setJamRoom({
        code: data.session.code,
        hostSecret: data.hostSecret,
        hostName: data.session.hostName,
      });
    } catch {}
  }, [currentTrack, queue, queueIndex, user?.displayName]);

  const stopJamHost = useCallback(async () => {
    if (!jamRoom) return;
    try {
      await fetch(
        `/api/jam/${encodeURIComponent(jamRoom.code)}?hostSecret=${encodeURIComponent(jamRoom.hostSecret)}`,
        { method: 'DELETE' },
      );
    } catch {}
    setJamRoom(null);
  }, [jamRoom]);

  const triggerInstallPrompt = useCallback(async () => {
    if (!installPrompt) return;
    await installPrompt.prompt();
    await installPrompt.userChoice;
    setInstallPrompt(null);
  }, [installPrompt]);

  return {
    audioRef,
    ytContainerRef,
    homeTracks,
    recentTracks,
    relatedTracks,
    autoplayTrackIds,
    queueContextLabel,
    activeMood,
    loadingHome,
    queue,
    queueIndex,
    currentTrack,
    isPlaying,
    isLoadingStream,
    playbackMode,
    currentTime,
    duration,
    volume,
    playbackRate,
    repeatMode,
    shuffle,
    autoplay,
    notice,
    user,
    likedTracks,
    playlists,
    lyricsState,
    installPrompt,
    isIosSafariTip,
    jamRoom,
    setRepeatMode,
    setShuffle,
    setAutoplay,
    setNotice,
    setIsIosSafariTip,
    selectMood,
    playTrack,
    startTrackRadio,
    playAtQueueIndex,
    nextTrack,
    prevTrack,
    togglePlay,
    seekTo,
    setVolume,
    setPlaybackRate,
    addToQueue,
    removeFromQueue,
    toggleLike,
    createPlaylist,
    addTrackToPlaylist,
    refreshUserAndLibrary,
    startJamHost,
    stopJamHost,
    triggerInstallPrompt,
  };
}
