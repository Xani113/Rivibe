'use client';

import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import type { SyntheticEvent } from 'react';
import type { CloudTrack } from '@/lib/types';
import { formatTime, useWebPlayer } from '@/lib/web/useWebPlayer';

const FALLBACK_ARTWORK_SRC = '/icons/icon-192.png';

/** Replaces broken or missing artwork URLs cleanly without retry loops. */
function fallbackArtworkOnError(e: SyntheticEvent<HTMLImageElement>) {
  const img = e.currentTarget;
  if (img.dataset.fallbackApplied) return;
  img.dataset.fallbackApplied = '1';
  img.src = FALLBACK_ARTWORK_SRC;
}

/** YouTube serves a 120x90 gray ellipsis placeholder when hqdefault is unavailable. */
function fallbackYtPlaceholderOnLoad(e: SyntheticEvent<HTMLImageElement>) {
  const img = e.currentTarget;
  if (
    !img.dataset.fallbackApplied &&
    img.naturalWidth === 120 &&
    img.naturalHeight === 90 &&
    img.src.includes('ytimg.com')
  ) {
    img.dataset.fallbackApplied = '1';
    img.src = FALLBACK_ARTWORK_SRC;
  }
}

type WebTab = 'home' | 'search' | 'library' | 'history' | 'jam' | 'account';
type WatchTab = 'up_next' | 'lyrics' | 'related';
type AccentPresetId = 'violet' | 'ocean' | 'emerald' | 'rose' | 'amber' | 'crimson';

const ACCENT_PRESETS: ReadonlyArray<{
  id: AccentPresetId;
  label: string;
  accent: string;
  bright: string;
  glow: string;
}> = [
  { id: 'violet', label: 'Violet', accent: '#7c5cff', bright: '#a78bfa', glow: 'rgba(124, 92, 255, 0.24)' },
  { id: 'ocean', label: 'Ocean', accent: '#3b82f6', bright: '#60a5fa', glow: 'rgba(59, 130, 246, 0.24)' },
  { id: 'emerald', label: 'Emerald', accent: '#10b981', bright: '#34d399', glow: 'rgba(16, 185, 129, 0.24)' },
  { id: 'rose', label: 'Rose', accent: '#ec4899', bright: '#f472b6', glow: 'rgba(236, 72, 153, 0.24)' },
  { id: 'amber', label: 'Amber', accent: '#f59e0b', bright: '#fbbf24', glow: 'rgba(245, 158, 11, 0.24)' },
  { id: 'crimson', label: 'Crimson', accent: '#ef4444', bright: '#f87171', glow: 'rgba(239, 68, 68, 0.24)' },
];

const HOME_MOODS = ['All', 'Chill', 'Focus', 'Late Night', 'Workout', 'Indie', 'Jazz'] as const;

function getTrackFormatBadge(track: CloudTrack): string {
  const url = (track.audioUrl ?? track.externalUrl ?? '').toLowerCase().split('?')[0] ?? '';
  if (url.endsWith('.flac')) return 'FLAC · STREAM';
  if (url.endsWith('.m4a') || url.endsWith('.mp4')) {
    return track.streamType === 'preview' ? 'M4A · PREVIEW' : 'M4A · STREAM';
  }
  if (url.endsWith('.mp3')) return 'MP3 · STREAM';
  if (url.endsWith('.opus')) return 'OPUS · STREAM';
  if (url.endsWith('.ogg')) return 'OGG · STREAM';
  if (url.endsWith('.aac')) return 'AAC · STREAM';
  if (track.streamType === 'preview') return 'AAC · PREVIEW';
  if (track.streamType === 'youtube' || track.youtubeVideoId) return 'OPUS · YT';
  return 'AUDIO · STREAM';
}

export function WebPlayerApp() {
  const player = useWebPlayer();
  const [tab, setTab] = useState<WebTab>('home');
  const [sidebarCollapsed, setSidebarCollapsed] = useState(false);
  const [searchQuery, setSearchQuery] = useState('');
  const [searchResults, setSearchResults] = useState<CloudTrack[]>([]);
  const [searching, setSearching] = useState(false);
  const [libSubTab, setLibSubTab] = useState<'playlists' | 'liked'>('playlists');
  const [historyFilter, setHistoryFilter] = useState('');
  const [pureBlackOled, setPureBlackOled] = useState(false);
  const [accentPreset, setAccentPreset] = useState<AccentPresetId>('violet');
  const [hapticsEnabled, setHapticsEnabled] = useState(true);

  const [watchOpen, setWatchOpen] = useState(false);
  const [watchTab, setWatchTab] = useState<WatchTab>('up_next');
  const [mutedBeforeVol, setMutedBeforeVol] = useState(0.9);

  const [newPlaylistName, setNewPlaylistName] = useState('');
  const [selectedPlaylistId, setSelectedPlaylistId] = useState<string | null>(null);
  const [joinJamCode, setJoinJamCode] = useState('');

  // Auth form state
  const [authMode, setAuthMode] = useState<'login' | 'register'>('login');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [displayName, setDisplayName] = useState('');
  const [authBusy, setAuthBusy] = useState(false);
  const [authError, setAuthError] = useState<string | null>(null);

  const quickPicksScrollRef = useRef<HTMLDivElement | null>(null);
  const keepStripScrollRef = useRef<HTMLDivElement | null>(null);
  const mainScrollRef = useRef<HTMLElement | null>(null);

  useEffect(() => {
    mainScrollRef.current?.scrollTo({ top: 0 });
  }, [tab]);

  useEffect(() => {
    try {
      const savedOled = window.localStorage.getItem('rivibe_oled');
      const savedAccent = window.localStorage.getItem('rivibe_accent') as AccentPresetId | null;
      const savedHaptics = window.localStorage.getItem('rivibe_haptics');
      if (savedOled === '1') setPureBlackOled(true);
      if (savedAccent && ACCENT_PRESETS.some((p) => p.id === savedAccent)) {
        setAccentPreset(savedAccent);
      }
      if (savedHaptics === '0') setHapticsEnabled(false);
    } catch {
      // Ignore storage restrictions
    }
  }, []);

  const activeAccent = useMemo(
    () => ACCENT_PRESETS.find((p) => p.id === accentPreset) ?? ACCENT_PRESETS[0]!,
    [accentPreset],
  );

  const pulseHaptic = useCallback(
    (ms = 8) => {
      if (!hapticsEnabled) return;
      try {
        navigator.vibrate?.(ms);
      } catch {
        // Unsupported browser
      }
    },
    [hapticsEnabled],
  );

  const toggleOled = () => {
    pulseHaptic(8);
    setPureBlackOled((prev) => {
      const next = !prev;
      try {
        window.localStorage.setItem('rivibe_oled', next ? '1' : '0');
      } catch {}
      return next;
    });
  };

  const selectAccent = (id: AccentPresetId) => {
    pulseHaptic(8);
    setAccentPreset(id);
    try {
      window.localStorage.setItem('rivibe_accent', id);
    } catch {}
  };

  const toggleHaptics = () => {
    setHapticsEnabled((prev) => {
      const next = !prev;
      try {
        window.localStorage.setItem('rivibe_haptics', next ? '1' : '0');
        if (next) navigator.vibrate?.(8);
      } catch {}
      return next;
    });
  };

  useEffect(() => {
    const clean = searchQuery.trim();
    if (!clean) {
      setSearchResults([]);
      setSearching(false);
      return;
    }
    const controller = new AbortController();
    const timer = window.setTimeout(async () => {
      setSearching(true);
      try {
        const res = await fetch(
          `/api/catalog/search?q=${encodeURIComponent(clean)}&limit=24`,
          { signal: controller.signal, cache: 'no-store' },
        );
        if (!res.ok) return;
        const json = (await res.json()) as { tracks?: CloudTrack[] };
        setSearchResults(json.tracks ?? []);
      } catch {
        // Abort or offline
      } finally {
        setSearching(false);
      }
    }, 240);
    return () => {
      window.clearTimeout(timer);
      controller.abort();
    };
  }, [searchQuery]);

  const likedIds = useMemo(
    () => new Set(player.likedTracks.map((t) => t.id)),
    [player.likedTracks],
  );

  const selectedPlaylist = useMemo(
    () => player.playlists.find((p) => p.id === selectedPlaylistId) ?? null,
    [player.playlists, selectedPlaylistId],
  );

  const activeLyricIndex = useMemo(() => {
    const lines = player.lyricsState.syncedLines;
    if (lines.length === 0) return -1;
    let active = -1;
    for (let i = 0; i < lines.length; i++) {
      if (player.currentTime + 0.25 >= lines[i]!.timeSec) {
        active = i;
      } else {
        break;
      }
    }
    return active;
  }, [player.currentTime, player.lyricsState.syncedLines]);

  const quickPicks = useMemo(() => player.homeTracks.slice(0, 12), [player.homeTracks]);
  const keepListening = useMemo(() => {
    if (player.recentTracks.length > 0) return player.recentTracks.slice(0, 12);
    return player.homeTracks.slice(8, 20);
  }, [player.homeTracks, player.recentTracks]);
  const discoverGrid = useMemo(() => player.homeTracks.slice(8), [player.homeTracks]);

  const scrollRow = (el: HTMLDivElement | null, dir: -1 | 1) => {
    if (!el) return;
    el.scrollBy({ left: dir * Math.max(300, Math.round(el.clientWidth * 0.72)), behavior: 'smooth' });
  };

  const handleGlobalShuffle = useCallback(() => {
    const pool =
      tab === 'search' && searchResults.length > 0
        ? searchResults
        : tab === 'history' && player.recentTracks.length > 0
          ? player.recentTracks
          : tab === 'library' && selectedPlaylist && selectedPlaylist.tracks.length > 0
            ? selectedPlaylist.tracks
            : tab === 'library' && (libSubTab === 'liked' || player.likedTracks.length > 0) && player.likedTracks.length > 0
              ? player.likedTracks
              : player.homeTracks;
    if (pool.length === 0) {
      player.setNotice('No tracks available to shuffle yet.');
      return;
    }
    const copy = [...pool];
    for (let i = copy.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1));
      const tmp = copy[i]!;
      copy[i] = copy[j]!;
      copy[j] = tmp;
    }
    player.setShuffle(true);
    void player.playTrack(copy[0]!, copy, { appendSimilar: false, sourceLabel: 'Shuffled Mix' });
  }, [libSubTab, player, searchResults, selectedPlaylist, tab]);

  const handleToggleMute = () => {
    if (player.volume > 0.01) {
      setMutedBeforeVol(player.volume);
      player.setVolume(0);
    } else {
      player.setVolume(mutedBeforeVol > 0.05 ? mutedBeforeVol : 0.9);
    }
  };

  const handleAuthSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setAuthBusy(true);
    setAuthError(null);
    try {
      const endpoint = authMode === 'login' ? '/api/auth/login' : '/api/auth/register';
      const payload =
        authMode === 'login'
          ? { email: email.trim(), password }
          : { email: email.trim(), password, displayName: displayName.trim() || 'RiVibe Listener' };
      const res = await fetch(endpoint, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(payload),
      });
      const data = (await res.json()) as { error?: { message?: string } };
      if (!res.ok) {
        setAuthError(data.error?.message ?? 'Authentication failed');
        return;
      }
      setPassword('');
      await player.refreshUserAndLibrary();
      setTab('library');
    } catch {
      setAuthError('Network error while signing in.');
    } finally {
      setAuthBusy(false);
    }
  };

  const track = player.currentTrack;
  const pct =
    player.duration > 0 ? Math.min(100, Math.max(0, (player.currentTime / player.duration) * 100)) : 0;
  const userInitial = (player.user?.displayName?.[0] ?? 'R').toUpperCase();

  return (
    <div
      className="rv-shell"
      data-oled={pureBlackOled ? 'true' : 'false'}
      style={
        {
          '--rv-bg': pureBlackOled ? '#000000' : '#090b10',
          '--rv-surface': pureBlackOled ? '#0a0a0d' : '#0f131b',
          '--rv-accent': activeAccent.accent,
          '--rv-accent-bright': activeAccent.bright,
          '--rv-accent-glow': activeAccent.glow,
        } as React.CSSProperties
      }
    >
      {/* Persistent audio elements (hidden non-clickable YouTube embed keeps >=200x200 policy without stealing clicks) */}
      <audio ref={player.audioRef} playsInline preload="auto" style={{ display: 'none' }} />
      <div
        ref={player.ytContainerRef}
        aria-hidden="true"
        tabIndex={-1}
        style={{
          position: 'fixed',
          left: 0,
          bottom: 0,
          width: 240,
          height: 200,
          opacity: 0.001,
          pointerEvents: 'none',
          overflow: 'hidden',
          zIndex: -1,
        }}
      />

      {/* Sticky Full-Width Top Navigation Bar (YouTube Music Web style on Desktop) */}
      <header className="rv-topbar rv-desktop-only">
        <div className="rv-topbar-brand">
          <button
            type="button"
            className="rv-icon-circle-btn rv-desktop-only"
            onClick={() => setSidebarCollapsed((c) => !c)}
            aria-label={sidebarCollapsed ? 'Expand sidebar' : 'Collapse sidebar'}
            title={sidebarCollapsed ? 'Expand sidebar' : 'Collapse sidebar'}
          >
            <MenuIcon size={20} />
          </button>
          <button
            type="button"
            className="rv-brand-btn"
            onClick={() => {
              setTab('home');
              setWatchOpen(false);
            }}
          >
            <img src="/icons/icon-192.png" alt="RiVibe" width={30} height={30} className="rv-logo" />
            <span className="rv-brand-title">RiVibe</span>
          </button>
        </div>

        {/* Always-present inline Search bar across all pages */}
        <div className="rv-top-search-wrap">
          <div className="rv-top-search-field">
            <SearchIcon size={17} />
            <input
              type="search"
              value={searchQuery}
              onFocus={() => {
                if (tab !== 'search') setTab('search');
                setWatchOpen(false);
              }}
              onChange={(e) => {
                setSearchQuery(e.target.value);
                if (tab !== 'search') setTab('search');
                if (watchOpen) setWatchOpen(false);
              }}
              placeholder="Search songs, albums, artists..."
              className="rv-top-search-input"
              aria-label="Search songs, albums, artists"
            />
            {searchQuery && (
              <button
                type="button"
                onClick={() => setSearchQuery('')}
                className="rv-search-clear-x"
                aria-label="Clear search"
              >
                <CloseIcon size={15} />
              </button>
            )}
          </div>
        </div>

        <div className="rv-topbar-actions">
          <button
            type="button"
            onClick={handleGlobalShuffle}
            className="rv-chip-btn rv-desktop-only"
            title="Shuffle current feed"
            style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }}
          >
            <ShuffleIcon size={15} />
            <span>Shuffle</span>
          </button>
          {player.jamRoom && (
            <button
              type="button"
              onClick={() => {
                setTab('jam');
                setWatchOpen(false);
              }}
              className="rv-jam-live-pill"
            >
              JAM · {player.jamRoom.code}
            </button>
          )}
          {player.installPrompt && (
            <button
              type="button"
              onClick={() => void player.triggerInstallPrompt()}
              className="rv-chip-btn rv-accent-chip"
            >
              Install
            </button>
          )}
          <button
            type="button"
            onClick={() => {
              setTab('account');
              setWatchOpen(false);
            }}
            className="rv-avatar-badge"
            title={player.user ? `${player.user.displayName} (Synced)` : 'Sign In & Sync'}
          >
            {userInitial}
            {player.user && <span className="rv-online-dot" />}
          </button>
        </div>
      </header>

      {/* Mobile Chrome / Safari Header (matches Android _ObsidianTopBar) */}
      <header className="rv-mobile-topbar">
        <button
          type="button"
          onClick={() => {
            setTab('account');
            setWatchOpen(false);
          }}
          className="rv-avatar-badge"
          style={{ flexShrink: 0 }}
          aria-label={player.user ? `${player.user.displayName} account` : 'Sign In & Sync'}
        >
          {userInitial}
          {player.user && <span className="rv-online-dot" />}
        </button>

        {tab === 'home' ? (
          <div className="rv-mobile-mood-strip" role="tablist" aria-label="Mood filters">
            {HOME_MOODS.map((mood) => {
              const active = player.activeMood === mood;
              return (
                <button
                  key={mood}
                  type="button"
                  role="tab"
                  aria-selected={active}
                  onClick={() => void player.selectMood(mood)}
                  className={`rv-mood-pill ${active ? 'active' : ''}`}
                >
                  {mood}
                </button>
              );
            })}
          </div>
        ) : (
          <div className="rv-mobile-header-title">
            {tab === 'search'
              ? 'Search'
              : tab === 'library'
                ? 'Your Library'
                : tab === 'history'
                  ? 'Your History'
                  : tab === 'jam'
                    ? 'Shared Jam'
                    : 'Your Account'}
          </div>
        )}

        {player.jamRoom && (
          <button
            type="button"
            onClick={() => {
              setTab('jam');
              setWatchOpen(false);
            }}
            className="rv-jam-live-pill"
            style={{ flexShrink: 0 }}
          >
            JAM · {player.jamRoom.code}
          </button>
        )}
      </header>

      {/* Main Workspace Area: Collapsible Left Rail + Full-Width Content Feed */}
      <div className="rv-workspace">
        <aside className={`rv-sidebar ${sidebarCollapsed ? 'collapsed' : ''}`}>
          <nav className="rv-side-nav" aria-label="Main navigation">
            {(
              [
                ['home', 'Home', HomeIcon],
                ['search', 'Explore', SearchIcon],
                ['library', 'Library', LibraryIcon],
                ['history', 'History', HistoryIcon],
                ['jam', 'Shared Jam', JamIcon],
              ] as const
            ).map(([id, label, Icon]) => (
              <button
                key={id}
                type="button"
                onClick={() => {
                  setTab(id);
                  setWatchOpen(false);
                }}
                className={`rv-nav-btn ${tab === id && !watchOpen ? 'active' : ''}`}
                title={label}
              >
                <span className="rv-nav-ico">
                  <Icon size={20} active={tab === id && !watchOpen} />
                </span>
                <span className="rv-nav-label">{label}</span>
              </button>
            ))}
          </nav>

          {!sidebarCollapsed && (
            <>
              <div className="rv-rail-divider" />
              <div className="rv-rail-playlists">
                <button
                  type="button"
                  className="rv-new-pl-pill"
                  onClick={() => {
                    setSelectedPlaylistId(null);
                    setTab('library');
                    setWatchOpen(false);
                  }}
                >
                  + New playlist
                </button>

                <button
                  type="button"
                  className="rv-rail-pl-item"
                  onClick={() => {
                    setSelectedPlaylistId(null);
                    setTab('library');
                    setWatchOpen(false);
                  }}
                >
                  <span className="rv-rail-pl-title">Liked Music</span>
                  <span className="rv-rail-pl-sub">{player.likedTracks.length} songs</span>
                </button>

                {player.playlists.map((pl) => (
                  <button
                    key={pl.id}
                    type="button"
                    className={`rv-rail-pl-item ${selectedPlaylistId === pl.id && tab === 'library' ? 'active' : ''}`}
                    onClick={() => {
                      setSelectedPlaylistId(pl.id);
                      setTab('library');
                      setWatchOpen(false);
                    }}
                  >
                    <span className="rv-rail-pl-title">{pl.name}</span>
                    <span className="rv-rail-pl-sub">{pl.tracks.length} tracks</span>
                  </button>
                ))}
              </div>
            </>
          )}
        </aside>

        <main ref={mainScrollRef} className="rv-main">
          <div className="rv-content-inner">
            {player.isIosSafariTip && (
              <div className="rv-ios-tip">
                <span>
                  Install on iPhone: tap <strong>Share</strong> then <strong>Add to Home Screen</strong> for full-screen streaming.
                </span>
                <button type="button" onClick={() => player.setIsIosSafariTip(false)} aria-label="Dismiss tip">
                  <CloseIcon size={15} />
                </button>
              </div>
            )}

            {player.notice && (
              <div className="rv-toast" onClick={() => player.setNotice(null)}>
                <span>{player.notice}</span>
                <span className="rv-toast-dim">Dismiss</span>
              </div>
            )}

            {/* HOME TAB */}
            {tab === 'home' && (
              <section className="rv-section">
                {/* Mood / Activity Filter Chips (Desktop inline; Mobile shows in sticky topbar) */}
                <div className="rv-mood-strip rv-desktop-only" role="tablist" aria-label="Mood filters">
                  {HOME_MOODS.map((mood) => {
                    const active = player.activeMood === mood;
                    return (
                      <button
                        key={mood}
                        type="button"
                        role="tab"
                        aria-selected={active}
                        onClick={() => void player.selectMood(mood)}
                        className={`rv-mood-pill ${active ? 'active' : ''}`}
                      >
                        {mood}
                      </button>
                    );
                  })}
                </div>

                {/* Quick Picks (YouTube Music 4-row multi-column grid; click starts Song Radio) */}
                <div className="rv-section-head">
                  <div>
                    <div className="rv-eyebrow">START RADIO FROM A SONG</div>
                    <h2 className="rv-section-title">Quick Picks</h2>
                  </div>
                  <div className="rv-head-controls">
                    {quickPicks.length > 0 && (
                      <button
                        type="button"
                        className="rv-playall-pill"
                        onClick={() =>
                          void player.playTrack(quickPicks[0]!, player.homeTracks, {
                            appendSimilar: false,
                            sourceLabel: 'Quick Picks',
                          })
                        }
                      >
                        Play all
                      </button>
                    )}
                    <button
                      type="button"
                      className="rv-carousel-arrow rv-desktop-only"
                      onClick={() => scrollRow(quickPicksScrollRef.current, -1)}
                      aria-label="Scroll Quick Picks left"
                    >
                      ‹
                    </button>
                    <button
                      type="button"
                      className="rv-carousel-arrow rv-desktop-only"
                      onClick={() => scrollRow(quickPicksScrollRef.current, 1)}
                      aria-label="Scroll Quick Picks right"
                    >
                      ›
                    </button>
                  </div>
                </div>

                {player.loadingHome && quickPicks.length === 0 ? (
                  <div className="rv-muted" style={{ padding: '28px 0' }}>
                    Loading live catalog...
                  </div>
                ) : (
                  <>
                    <div ref={quickPicksScrollRef} className="rv-ytm-quickpicks">
                      {quickPicks.map((item) => (
                        <TrackListRow
                          key={`qp-${item.id}`}
                          track={item}
                          compact
                          active={track?.id === item.id}
                          isPlaying={player.isPlaying && track?.id === item.id}
                          liked={likedIds.has(item.id)}
                          onPlay={() =>
                            void player.playTrack(item, undefined, {
                              appendSimilar: true,
                              sourceLabel: `Radio · ${item.title}`,
                            })
                          }
                          onQueue={() => player.addToQueue(item)}
                          onToggleLike={() => void player.toggleLike(item)}
                          onStartRadio={() => void player.startTrackRadio(item)}
                          playlists={player.playlists}
                          onAddToPlaylist={(pid) => void player.addTrackToPlaylist(pid, item)}
                        />
                      ))}
                    </div>

                    {keepListening.length > 0 && (
                      <div style={{ marginTop: 28 }}>
                        <div className="rv-section-head">
                          <div>
                            <div className="rv-eyebrow">
                              {player.recentTracks.length > 0 ? 'RECENTLY PLAYED' : 'POPULAR MIXES'}
                            </div>
                            <h2 className="rv-section-title">
                              {player.recentTracks.length > 0 ? 'Listen Again' : 'Keep Listening'}
                            </h2>
                          </div>
                          <div className="rv-head-controls rv-desktop-only">
                            <button
                              type="button"
                              className="rv-carousel-arrow"
                              onClick={() => scrollRow(keepStripScrollRef.current, -1)}
                              aria-label="Scroll Listen Again left"
                            >
                              ‹
                            </button>
                            <button
                              type="button"
                              className="rv-carousel-arrow"
                              onClick={() => scrollRow(keepStripScrollRef.current, 1)}
                              aria-label="Scroll Listen Again right"
                            >
                              ›
                            </button>
                          </div>
                        </div>
                        <div ref={keepStripScrollRef} className="rv-hstrip">
                          {keepListening.map((item) => (
                            <SquareTrackCard
                              key={`keep-${item.id}`}
                              track={item}
                              stripWidth
                              active={track?.id === item.id}
                              isPlaying={player.isPlaying && track?.id === item.id}
                              onPlay={() =>
                                void player.playTrack(item, undefined, {
                                  appendSimilar: true,
                                  sourceLabel: `Radio · ${item.title}`,
                                })
                              }
                              onQueue={() => player.addToQueue(item)}
                            />
                          ))}
                        </div>
                      </div>
                    )}

                    {discoverGrid.length > 0 && (
                      <div style={{ marginTop: 28 }}>
                        <div className="rv-section-head">
                          <div>
                            <div className="rv-eyebrow">GLOBAL DISCOVER</div>
                            <h2 className="rv-section-title">Trending & For You</h2>
                          </div>
                        </div>
                        <div className="rv-grid">
                          {discoverGrid.map((item) => (
                            <SquareTrackCard
                              key={`disc-${item.id}`}
                              track={item}
                              active={track?.id === item.id}
                              isPlaying={player.isPlaying && track?.id === item.id}
                              onPlay={() =>
                                void player.playTrack(item, undefined, {
                                  appendSimilar: true,
                                  sourceLabel: `Radio · ${item.title}`,
                                })
                              }
                              onQueue={() => player.addToQueue(item)}
                            />
                          ))}
                        </div>
                      </div>
                    )}
                  </>
                )}
              </section>
            )}

            {/* SEARCH TAB */}
            {tab === 'search' && (
              <section className="rv-section">
                <div className="rv-mobile-search-box">
                  <SearchIcon size={18} />
                  <input
                    type="search"
                    value={searchQuery}
                    onChange={(e) => setSearchQuery(e.target.value)}
                    placeholder="What do you want to listen to?"
                    className="rv-top-search-input"
                    aria-label="What do you want to listen to?"
                  />
                  {searchQuery && (
                    <button
                      type="button"
                      onClick={() => setSearchQuery('')}
                      className="rv-search-clear-x"
                      aria-label="Clear search"
                    >
                      <CloseIcon size={16} />
                    </button>
                  )}
                </div>

                <div className="rv-section-head">
                  <div>
                    <div className="rv-eyebrow">YOUTUBE MUSIC · AUDIUS · CATALOG</div>
                    <h2 className="rv-section-title">
                      {searchQuery.trim() ? `Results for "${searchQuery.trim()}"` : 'Explore Music'}
                    </h2>
                  </div>
                </div>
                {searching && (
                  <div className="rv-muted" style={{ marginBottom: 10 }}>
                    Searching YouTube Music, Audius & catalog...
                  </div>
                )}
                <div className="rv-list">
                  {(searchResults.length > 0
                    ? searchResults
                    : searchQuery.trim()
                      ? []
                      : player.homeTracks
                  ).map((item) => (
                    <TrackListRow
                      key={item.id}
                      track={item}
                      active={track?.id === item.id}
                      isPlaying={player.isPlaying && track?.id === item.id}
                      liked={likedIds.has(item.id)}
                      onPlay={() =>
                        void player.playTrack(item, undefined, {
                          appendSimilar: true,
                          sourceLabel: `Radio · ${item.title}`,
                        })
                      }
                      onQueue={() => player.addToQueue(item)}
                      onToggleLike={() => void player.toggleLike(item)}
                      onStartRadio={() => void player.startTrackRadio(item)}
                      playlists={player.playlists}
                      onAddToPlaylist={(pid) => void player.addTrackToPlaylist(pid, item)}
                    />
                  ))}
                  {!searching && searchQuery.trim().length > 0 && searchResults.length === 0 && (
                    <div className="rv-empty">No matching songs found. Try another title or artist.</div>
                  )}
                </div>
              </section>
            )}

            {/* LIBRARY TAB */}
            {tab === 'library' && (
              <section className="rv-section">
                {!player.user && (
                  <div className="rv-card-banner">
                    <div>
                      <strong>Sync with your Android App</strong>
                      <div className="rv-muted">
                        Sign in to sync your Turso cloud playlists and liked songs across desktop & mobile.
                      </div>
                    </div>
                    <button type="button" className="rv-accent-btn" onClick={() => setTab('account')}>
                      Sign In
                    </button>
                  </div>
                )}

                {selectedPlaylist ? (
                  <div>
                    <button
                      type="button"
                      className="rv-back-link"
                      onClick={() => setSelectedPlaylistId(null)}
                    >
                      ← Back to Library
                    </button>
                    <div className="rv-pl-header">
                      <div>
                        <h2 className="rv-section-title" style={{ marginBottom: 4 }}>
                          {selectedPlaylist.name}
                        </h2>
                        <div className="rv-muted">{selectedPlaylist.tracks.length} songs</div>
                      </div>
                      {selectedPlaylist.tracks.length > 0 && (
                        <button
                          type="button"
                          className="rv-accent-btn"
                          onClick={() =>
                            void player.playTrack(selectedPlaylist.tracks[0]!, selectedPlaylist.tracks, {
                              appendSimilar: false,
                              sourceLabel: selectedPlaylist.name,
                            })
                          }
                        >
                          Play All
                        </button>
                      )}
                    </div>
                    <div className="rv-list">
                      {selectedPlaylist.tracks.map((item) => (
                        <TrackListRow
                          key={item.id}
                          track={item}
                          active={track?.id === item.id}
                          isPlaying={player.isPlaying && track?.id === item.id}
                          liked={likedIds.has(item.id)}
                          onPlay={() =>
                            void player.playTrack(item, selectedPlaylist.tracks, {
                              appendSimilar: false,
                              sourceLabel: selectedPlaylist.name,
                            })
                          }
                          onQueue={() => player.addToQueue(item)}
                          onToggleLike={() => void player.toggleLike(item)}
                          onStartRadio={() => void player.startTrackRadio(item)}
                        />
                      ))}
                    </div>
                  </div>
                ) : (
                  <>
                    {/* Android-style sub-tab chips for Mobile Chrome / Safari (web-supported tabs only) */}
                    <div className="rv-mobile-subtabs">
                      <button
                        type="button"
                        onClick={() => setLibSubTab('playlists')}
                        className={`rv-mood-pill ${libSubTab === 'playlists' ? 'active' : ''}`}
                      >
                        Playlists ({player.playlists.length})
                      </button>
                      <button
                        type="button"
                        onClick={() => setLibSubTab('liked')}
                        className={`rv-mood-pill ${libSubTab === 'liked' ? 'active' : ''}`}
                      >
                        Liked ({player.likedTracks.length})
                      </button>
                    </div>

                    <div className={`rv-lib-section ${libSubTab === 'playlists' ? 'mobile-visible' : ''}`}>
                      <form
                        className="rv-create-pl"
                        onSubmit={(e) => {
                          e.preventDefault();
                          if (newPlaylistName.trim()) {
                            void player.createPlaylist(newPlaylistName);
                            setNewPlaylistName('');
                          }
                        }}
                      >
                        <input
                          value={newPlaylistName}
                          onChange={(e) => setNewPlaylistName(e.target.value)}
                          placeholder="New playlist name..."
                          className="rv-input"
                        />
                        <button type="submit" className="rv-accent-btn">
                          Create Playlist
                        </button>
                      </form>

                      <div
                        className="rv-liked-hero"
                        onClick={() => {
                          if (player.likedTracks.length > 0) {
                            void player.playTrack(player.likedTracks[0]!, player.likedTracks, {
                              appendSimilar: false,
                              sourceLabel: 'Liked Songs',
                            });
                          }
                        }}
                      >
                        <div className="rv-liked-heart-badge">
                          <HeartIcon size={24} filled />
                        </div>
                        <div>
                          <div style={{ fontSize: 16, fontWeight: 700 }}>Liked Music</div>
                          <div className="rv-muted">
                            {player.likedTracks.length} {player.likedTracks.length === 1 ? 'track' : 'tracks'} · Click to play
                          </div>
                        </div>
                      </div>

                      <h2 className="rv-section-title" style={{ marginTop: 20, marginBottom: 12 }}>
                        Playlists ({player.playlists.length})
                      </h2>
                      <div className="rv-pl-grid">
                        {player.playlists.map((pl) => (
                          <button
                            key={pl.id}
                            type="button"
                            className="rv-pl-card"
                            onClick={() => setSelectedPlaylistId(pl.id)}
                          >
                            <div className="rv-pl-art-wrap">
                              {pl.coverUrl || pl.tracks[0]?.artworkUrl ? (
                                <img
                                  src={pl.coverUrl || pl.tracks[0]?.artworkUrl}
                                  alt=""
                                  className="rv-pl-art"
                                  onLoad={fallbackYtPlaceholderOnLoad}
                                  onError={fallbackArtworkOnError}
                                />
                              ) : (
                                <div className="rv-pl-art-placeholder">
                                  <LibraryIcon size={22} />
                                </div>
                              )}
                            </div>
                            <div className="rv-pl-name">{pl.name}</div>
                            <div className="rv-muted">{pl.tracks.length} tracks</div>
                          </button>
                        ))}
                      </div>
                    </div>

                    <div className={`rv-lib-section ${libSubTab === 'liked' ? 'mobile-visible' : ''}`}>
                      <div className="rv-section-head" style={{ marginTop: 24, marginBottom: 10 }}>
                        <h2 className="rv-section-title">
                          Liked Songs ({player.likedTracks.length})
                        </h2>
                        {player.likedTracks.length > 0 && (
                          <button
                            type="button"
                            className="rv-playall-pill"
                            onClick={() =>
                              void player.playTrack(player.likedTracks[0]!, player.likedTracks, {
                                appendSimilar: false,
                                sourceLabel: 'Liked Songs',
                              })
                            }
                          >
                            Play all
                          </button>
                        )}
                      </div>
                      <div className="rv-list">
                        {player.likedTracks.map((item) => (
                          <TrackListRow
                            key={item.id}
                            track={item}
                            active={track?.id === item.id}
                            isPlaying={player.isPlaying && track?.id === item.id}
                            liked
                            onPlay={() =>
                              void player.playTrack(item, player.likedTracks, {
                                appendSimilar: false,
                                sourceLabel: 'Liked Songs',
                              })
                            }
                            onQueue={() => player.addToQueue(item)}
                            onToggleLike={() => void player.toggleLike(item)}
                            onStartRadio={() => void player.startTrackRadio(item)}
                          />
                        ))}
                        {player.likedTracks.length === 0 && (
                          <div className="rv-empty">Tap the heart on any song to save it to Liked Music.</div>
                        )}
                      </div>
                    </div>
                  </>
                )}
              </section>
            )}

            {/* HISTORY TAB */}
            {tab === 'history' && (
              <section className="rv-section">
                <div className="rv-mobile-search-box" style={{ marginBottom: 12 }}>
                  <SearchIcon size={17} />
                  <input
                    type="search"
                    value={historyFilter}
                    onChange={(e) => setHistoryFilter(e.target.value)}
                    placeholder="Filter listening history..."
                    className="rv-top-search-input"
                    aria-label="Filter listening history"
                  />
                  {historyFilter && (
                    <button
                      type="button"
                      onClick={() => setHistoryFilter('')}
                      className="rv-search-clear-x"
                      aria-label="Clear history filter"
                    >
                      <CloseIcon size={15} />
                    </button>
                  )}
                </div>

                <div className="rv-section-head">
                  <div>
                    <div className="rv-eyebrow">RECENTLY PLAYED</div>
                    <h2 className="rv-section-title">Listening History ({player.recentTracks.length})</h2>
                  </div>
                  {player.recentTracks.length > 0 && (
                    <button
                      type="button"
                      className="rv-playall-pill"
                      onClick={() =>
                        void player.playTrack(player.recentTracks[0]!, player.recentTracks, {
                          appendSimilar: false,
                          sourceLabel: 'History',
                        })
                      }
                    >
                      Play all
                    </button>
                  )}
                </div>

                <div className="rv-list">
                  {player.recentTracks
                    .filter((item) => {
                      const q = historyFilter.trim().toLowerCase();
                      if (!q) return true;
                      return (
                        item.title.toLowerCase().includes(q) ||
                        item.artist.toLowerCase().includes(q)
                      );
                    })
                    .map((item) => (
                      <TrackListRow
                        key={`hist-${item.id}`}
                        track={item}
                        active={track?.id === item.id}
                        isPlaying={player.isPlaying && track?.id === item.id}
                        liked={likedIds.has(item.id)}
                        onPlay={() =>
                          void player.playTrack(item, player.recentTracks, {
                            appendSimilar: true,
                            sourceLabel: 'History',
                          })
                        }
                        onQueue={() => player.addToQueue(item)}
                        onToggleLike={() => void player.toggleLike(item)}
                        onStartRadio={() => void player.startTrackRadio(item)}
                        playlists={player.playlists}
                        onAddToPlaylist={(pid) => void player.addTrackToPlaylist(pid, item)}
                      />
                    ))}
                  {player.recentTracks.length === 0 && (
                    <div className="rv-empty">Songs you play here appear in your listening history.</div>
                  )}
                </div>
              </section>
            )}

            {/* JAM TAB */}
            {tab === 'jam' && (
              <section className="rv-section">
                <div className="rv-card-banner" style={{ flexDirection: 'column', alignItems: 'flex-start', gap: 12 }}>
                  <div>
                    <strong>Host a Shared Jam Room</strong>
                    <div className="rv-muted">
                      Share the link or 6-character code so friends on iPhone, Android, or Laptop can queue tracks live.
                    </div>
                  </div>
                  {player.jamRoom ? (
                    <div style={{ display: 'grid', gap: 10, width: '100%' }}>
                      <div className="rv-jam-code">CODE: {player.jamRoom.code}</div>
                      <div className="rv-muted">
                        Guest link: <code>/jam/{player.jamRoom.code}</code>
                      </div>
                      <div style={{ display: 'flex', gap: 10, flexWrap: 'wrap' }}>
                        <button
                          type="button"
                          className="rv-accent-btn"
                          onClick={() => {
                            const url = `${window.location.origin}/jam/${player.jamRoom!.code}`;
                            void navigator.clipboard?.writeText(url);
                            player.setNotice('Copied Jam invite link');
                          }}
                        >
                          Copy Link
                        </button>
                        <button type="button" className="rv-chip-btn" onClick={() => void player.stopJamHost()}>
                          End Jam
                        </button>
                      </div>
                    </div>
                  ) : (
                    <button type="button" className="rv-accent-btn" onClick={() => void player.startJamHost()}>
                      Start Shared Jam
                    </button>
                  )}
                </div>

                <div className="rv-card-banner" style={{ marginTop: 14, flexDirection: 'column', alignItems: 'flex-start', gap: 10 }}>
                  <strong>Join a Friend&apos;s Jam</strong>
                  <form
                    style={{ display: 'flex', gap: 8, width: '100%' }}
                    onSubmit={(e) => {
                      e.preventDefault();
                      const code = joinJamCode.trim().toUpperCase();
                      if (code) window.location.href = `/jam/${encodeURIComponent(code)}`;
                    }}
                  >
                    <input
                      value={joinJamCode}
                      onChange={(e) => setJoinJamCode(e.target.value)}
                      placeholder="Enter 6-char Jam code..."
                      className="rv-input"
                    />
                    <button type="submit" className="rv-accent-btn">
                      Join
                    </button>
                  </form>
                </div>
              </section>
            )}

            {/* ACCOUNT TAB */}
            {tab === 'account' && (
              <section className="rv-section">
                {player.user ? (
                  <div className="rv-card-banner" style={{ flexDirection: 'column', alignItems: 'flex-start', gap: 10 }}>
                    <div style={{ display: 'flex', alignItems: 'center', gap: 12 }}>
                      <span className="rv-avatar-badge" style={{ width: 42, height: 42, fontSize: 17 }}>
                        {userInitial}
                        <span className="rv-online-dot" />
                      </span>
                      <div>
                        <div style={{ fontSize: 18, fontWeight: 700 }}>{player.user.displayName}</div>
                        <div className="rv-muted">{player.user.email}</div>
                      </div>
                    </div>
                    <div className="rv-muted">
                      Synced {player.playlists.length} playlists · {player.likedTracks.length} liked songs
                    </div>
                  </div>
                ) : (
                  <form onSubmit={(e) => void handleAuthSubmit(e)} className="rv-auth-card">
                    <div style={{ display: 'flex', gap: 8 }}>
                      <button
                        type="button"
                        onClick={() => setAuthMode('login')}
                        className={`rv-chip-btn ${authMode === 'login' ? 'rv-accent-chip' : ''}`}
                      >
                        Sign In
                      </button>
                      <button
                        type="button"
                        onClick={() => setAuthMode('register')}
                        className={`rv-chip-btn ${authMode === 'register' ? 'rv-accent-chip' : ''}`}
                      >
                        Create Account
                      </button>
                    </div>
                    {authMode === 'register' && (
                      <input
                        value={displayName}
                        onChange={(e) => setDisplayName(e.target.value)}
                        placeholder="Display Name"
                        className="rv-input"
                      />
                    )}
                    <input
                      type="email"
                      required
                      value={email}
                      onChange={(e) => setEmail(e.target.value)}
                      placeholder="Email address"
                      className="rv-input"
                    />
                    <input
                      type="password"
                      required
                      value={password}
                      onChange={(e) => setPassword(e.target.value)}
                      placeholder="Password (min 8 chars)"
                      className="rv-input"
                    />
                    {authError && <div style={{ color: '#F87171', fontSize: 13 }}>{authError}</div>}
                    <button type="submit" disabled={authBusy} className="rv-accent-btn">
                      {authBusy ? 'Please wait...' : authMode === 'login' ? 'Sign In & Sync' : 'Create Account'}
                    </button>
                  </form>
                )}

                {/* Appearance & Feedback Controls (mirrors Android SettingsScreen) */}
                <div className="rv-appearance-card" style={{ marginTop: 16 }}>
                  <div className="rv-eyebrow" style={{ marginBottom: 4 }}>APPEARANCE &amp; FEEDBACK</div>
                  <div className="rv-setting-row">
                    <div>
                      <div className="rv-setting-title">Pure Black (OLED)</div>
                      <div className="rv-muted">Use true #000000 canvas for deeper contrast</div>
                    </div>
                    <button
                      type="button"
                      role="switch"
                      aria-checked={pureBlackOled}
                      onClick={toggleOled}
                      className={`rv-switch-btn ${pureBlackOled ? 'on' : ''}`}
                      aria-label="Toggle Pure Black OLED mode"
                    >
                      <span className="rv-switch-thumb" />
                    </button>
                  </div>

                  <div className="rv-setting-divider" />

                  <div style={{ display: 'grid', gap: 8 }}>
                    <div>
                      <div className="rv-setting-title">Accent Color</div>
                      <div className="rv-muted">Customize active buttons, highlights &amp; lyric glow</div>
                    </div>
                    <div className="rv-accent-swatches">
                      {ACCENT_PRESETS.map((preset) => {
                        const selected = accentPreset === preset.id;
                        return (
                          <button
                            key={preset.id}
                            type="button"
                            onClick={() => selectAccent(preset.id)}
                            aria-pressed={selected}
                            className={`rv-swatch-pill ${selected ? 'active' : ''}`}
                            style={{
                              borderColor: selected ? preset.bright : 'rgba(255,255,255,0.12)',
                              background: selected ? preset.glow : 'rgba(255,255,255,0.04)',
                            }}
                          >
                            <span
                              className="rv-swatch-dot"
                              style={{ background: preset.accent }}
                            />
                            <span>{preset.label}</span>
                          </button>
                        );
                      })}
                    </div>
                  </div>

                  <div className="rv-setting-divider" />

                  <div className="rv-setting-row">
                    <div>
                      <div className="rv-setting-title">Haptic Feedback</div>
                      <div className="rv-muted">Subtle vibration ticks on supported mobile browsers</div>
                    </div>
                    <button
                      type="button"
                      role="switch"
                      aria-checked={hapticsEnabled}
                      onClick={toggleHaptics}
                      className={`rv-switch-btn ${hapticsEnabled ? 'on' : ''}`}
                      aria-label="Toggle haptic feedback"
                    >
                      <span className="rv-switch-thumb" />
                    </button>
                  </div>
                </div>
              </section>
            )}
          </div>
        </main>
      </div>

      {/* SLIDE-UP YOUTUBE MUSIC SPLIT WATCH OVERLAY (55/45 Artwork | Up Next / Lyrics / Related) */}
      {watchOpen && track && (
        <div className="rv-watch-overlay" role="dialog" aria-modal="true" aria-label="Now Playing Watch View">
          <div className="rv-watch-grid">
            {/* Left Stage: Large Artwork & Quick Actions */}
            <div className="rv-watch-stage">
              {/* Mobile Android NowPlayingSheet Header */}
              <div className="rv-mobile-np-header">
                <button
                  type="button"
                  className="rv-icon-circle-btn"
                  onClick={() => setWatchOpen(false)}
                  aria-label="Collapse player"
                >
                  <span style={{ display: 'inline-flex', transform: 'rotate(180deg)' }}>
                    <ChevronUpIcon size={22} />
                  </span>
                </button>
                <div className="rv-mobile-np-ctx">{player.queueContextLabel.toUpperCase()}</div>
                <button
                  type="button"
                  className="rv-icon-circle-btn"
                  onClick={() => void player.startTrackRadio(track)}
                  aria-label="Start Radio"
                  style={{ color: 'var(--rv-accent-bright)' }}
                >
                  <RadioIcon size={19} />
                </button>
              </div>

              <div className="rv-watch-art-wrap">
                <img
                  src={track.artworkUrl || '/icons/icon-512.png'}
                  alt={track.title}
                  className="rv-watch-cover"
                  onLoad={fallbackYtPlaceholderOnLoad}
                  onError={fallbackArtworkOnError}
                />
              </div>
              <div className="rv-watch-meta">
                <div style={{ minWidth: 0, flex: 1 }}>
                  <div className="rv-watch-eyebrow-row">
                    <div className="rv-eyebrow rv-desktop-only" style={{ marginBottom: 0 }}>
                      {player.queueContextLabel.toUpperCase()}
                    </div>
                    <span className="rv-format-badge" aria-label={`Audio format ${getTrackFormatBadge(track)}`}>
                      {getTrackFormatBadge(track)}
                    </span>
                  </div>
                  <div className="rv-watch-title">{track.title}</div>
                  <div className="rv-watch-artist">{track.artist}</div>
                </div>
                <div className="rv-watch-meta-actions">
                  <button
                    type="button"
                    onClick={() => void player.startTrackRadio(track)}
                    className="rv-squircle-btn rv-desktop-only"
                    title="Build radio from this song"
                    aria-label="Build radio from this song"
                    style={{ color: 'var(--rv-accent-bright)' }}
                  >
                    <RadioIcon size={18} />
                  </button>
                  <button
                    type="button"
                    onClick={() => void player.toggleLike(track)}
                    className={`rv-squircle-btn ${likedIds.has(track.id) ? 'liked' : ''}`}
                    title={likedIds.has(track.id) ? 'Unlike' : 'Like'}
                    aria-label={likedIds.has(track.id) ? 'Unlike' : 'Like'}
                  >
                    <HeartIcon size={18} filled={likedIds.has(track.id)} />
                  </button>
                </div>
              </div>

              {/* Mobile Android NowPlayingSheet Scrubber + 5-Button Transport */}
              <div className="rv-mobile-np-controls">
                <div className="rv-mobile-np-seek">
                  <input
                    type="range"
                    min={0}
                    max={Math.max(1, player.duration)}
                    value={Math.min(player.duration || 1, player.currentTime)}
                    onChange={(e) => player.seekTo(Number(e.target.value))}
                    aria-label="Seek timeline"
                    className="rv-mobile-seek-input"
                    style={{
                      background: `linear-gradient(to right, var(--rv-accent-bright, #a78bfa) ${pct}%, rgba(255,255,255,0.16) ${pct}%)`,
                    }}
                  />
                  <div className="rv-mobile-np-times">
                    <span>{formatTime(player.currentTime)}</span>
                    <span>{formatTime(player.duration)}</span>
                  </div>
                </div>

                <div className="rv-mobile-np-transport">
                  <button
                    type="button"
                    className={`rv-bar-ico-btn ${player.shuffle ? 'active' : ''}`}
                    onClick={() => player.setShuffle((s) => !s)}
                    aria-label="Toggle shuffle"
                  >
                    <ShuffleIcon size={20} />
                  </button>
                  <button
                    type="button"
                    className="rv-bar-ico-btn"
                    onClick={() => void player.prevTrack()}
                    aria-label="Previous track"
                  >
                    <PrevIcon size={26} />
                  </button>
                  <button
                    type="button"
                    className="rv-mobile-np-play"
                    onClick={() => void player.togglePlay()}
                    aria-label={player.isPlaying ? 'Pause' : 'Play'}
                  >
                    {player.isLoadingStream ? (
                      <span className="rv-spin-dot" />
                    ) : player.isPlaying ? (
                      <PauseIcon size={28} />
                    ) : (
                      <PlayIcon size={28} />
                    )}
                  </button>
                  <button
                    type="button"
                    className="rv-bar-ico-btn"
                    onClick={() => void player.nextTrack(true)}
                    aria-label="Next track"
                  >
                    <NextIcon size={26} />
                  </button>
                  <button
                    type="button"
                    className={`rv-bar-ico-btn ${player.repeatMode !== 'off' ? 'active' : ''}`}
                    onClick={() =>
                      player.setRepeatMode((m) => (m === 'off' ? 'all' : m === 'all' ? 'one' : 'off'))
                    }
                    aria-label={`Repeat: ${player.repeatMode}`}
                  >
                    <RepeatIcon size={20} one={player.repeatMode === 'one'} />
                  </button>
                </div>
              </div>
              <div className="rv-watch-speed-row">
                {[0.85, 1.0, 1.25].map((rate) => (
                  <button
                    key={rate}
                    type="button"
                    className={`rv-mini-pill ${player.playbackRate === rate ? 'active' : ''}`}
                    onClick={() => player.setPlaybackRate(rate)}
                  >
                    {rate}x
                  </button>
                ))}
              </div>
            </div>

            {/* Right Panel: UP NEXT / LYRICS / RELATED */}
            <div className="rv-watch-panel">
              <div className="rv-watch-tabs" role="tablist">
                {(
                  [
                    ['up_next', `UP NEXT (${player.queue.length})`],
                    ['lyrics', 'LYRICS'],
                    ['related', 'RELATED'],
                  ] as const
                ).map(([id, label]) => (
                  <button
                    key={id}
                    type="button"
                    role="tab"
                    aria-selected={watchTab === id}
                    className={`rv-watch-tab ${watchTab === id ? 'active' : ''}`}
                    onClick={() => setWatchTab(id)}
                  >
                    {label}
                  </button>
                ))}
              </div>

              <div className="rv-watch-panel-body">
                {watchTab === 'up_next' && (
                  <>
                    <div className="rv-upnext-bar">
                      <div className="rv-upnext-src">
                        Playing from <strong>{player.queueContextLabel}</strong>
                      </div>
                      <label className="rv-autoplay-toggle">
                        <span>Autoplay</span>
                        <input
                          type="checkbox"
                          checked={player.autoplay}
                          onChange={(e) => player.setAutoplay(e.target.checked)}
                        />
                      </label>
                    </div>
                    <div className="rv-q-list">
                      {player.queue.map((item, idx) => {
                        const prevIsExplicit =
                          idx > 0 && !player.autoplayTrackIds.has(player.queue[idx - 1]!.id);
                        const showRadioSplit =
                          idx > player.queueIndex &&
                          player.autoplayTrackIds.has(item.id) &&
                          prevIsExplicit;
                        return (
                          <div key={`${item.id}-${idx}`}>
                            {showRadioSplit && (
                              <div className="rv-radio-divider">Autoplay · Similar Music</div>
                            )}
                            <div className={`rv-q-row ${idx === player.queueIndex ? 'current' : ''}`}>
                              <button
                                type="button"
                                className="rv-q-main"
                                onClick={() => void player.playAtQueueIndex(idx)}
                              >
                                <div className="rv-q-art-wrap">
                                  <img
                                    src={item.artworkUrl || '/icons/icon-192.png'}
                                    alt=""
                                    width={40}
                                    height={40}
                                    className="rv-q-art"
                                    onLoad={fallbackYtPlaceholderOnLoad}
                                    onError={fallbackArtworkOnError}
                                  />
                                  {idx === player.queueIndex && player.isPlaying && (
                                    <div className="rv-q-eq">
                                      <EqualizerBars />
                                    </div>
                                  )}
                                </div>
                                <div style={{ minWidth: 0, flex: 1 }}>
                                  <div className="rv-q-title">{item.title}</div>
                                  <div className="rv-q-sub">
                                    {item.artist} · {formatTime(item.durationSec)}
                                  </div>
                                </div>
                              </button>
                              {idx !== player.queueIndex && (
                                <button
                                  type="button"
                                  className="rv-q-remove"
                                  onClick={() => player.removeFromQueue(idx)}
                                  title="Remove from queue"
                                  aria-label={`Remove ${item.title} from queue`}
                                >
                                  <CloseIcon size={14} />
                                </button>
                              )}
                            </div>
                          </div>
                        );
                      })}
                    </div>
                  </>
                )}

                {watchTab === 'lyrics' && (
                  <div className="rv-lyrics-panel">
                    {player.lyricsState.loading ? (
                      <div className="rv-muted">Loading synced lyrics...</div>
                    ) : player.lyricsState.syncedLines.length > 0 ? (
                      player.lyricsState.syncedLines.map((line, i) => {
                        const isActive = i === activeLyricIndex;
                        const dist = activeLyricIndex < 0 ? 1 : Math.abs(i - activeLyricIndex);
                        const opacity = isActive ? 1 : dist === 1 ? 0.66 : dist === 2 ? 0.46 : 0.34;
                        return (
                          <button
                            key={`${line.timeSec}-${i}`}
                            type="button"
                            onClick={() => {
                              pulseHaptic(8);
                              player.seekTo(line.timeSec);
                            }}
                            style={isActive ? undefined : { opacity }}
                            className={`rv-lyric-line ${isActive ? 'active' : ''}`}
                          >
                            {line.text}
                          </button>
                        );
                      })
                    ) : (
                      <pre className="rv-plain-lyrics">
                        {player.lyricsState.lyrics ?? 'Lyrics are unavailable for this track.'}
                      </pre>
                    )}
                  </div>
                )}

                {watchTab === 'related' && (
                  <div className="rv-q-list">
                    {player.relatedTracks.length === 0 ? (
                      <div className="rv-muted">Loading related songs from YouTube Music...</div>
                    ) : (
                      player.relatedTracks.map((item) => (
                        <TrackListRow
                          key={`rel-${item.id}`}
                          track={item}
                          compact
                          active={track.id === item.id}
                          isPlaying={player.isPlaying && track.id === item.id}
                          liked={likedIds.has(item.id)}
                          onPlay={() =>
                            void player.playTrack(item, undefined, {
                              appendSimilar: true,
                              sourceLabel: `Radio · ${item.title}`,
                            })
                          }
                          onQueue={() => player.addToQueue(item)}
                          onToggleLike={() => void player.toggleLike(item)}
                          onStartRadio={() => void player.startTrackRadio(item)}
                        />
                      ))
                    )}
                  </div>
                )}
              </div>
            </div>
          </div>
        </div>
      )}

      {/* Mobile Floating Global Shuffle FAB (matches Android _GlobalShuffleFab) */}
      {!watchOpen && (
        <button
          type="button"
          className="rv-mobile-shuffle-fab"
          onClick={handleGlobalShuffle}
          title="Shuffle play"
          aria-label="Shuffle play"
        >
          <ShuffleIcon size={22} />
        </button>
      )}

      {/* PERSISTENT FULL-WIDTH YOUTUBE MUSIC BOTTOM BAR (Desktop) / FLOATING ANDROID PILL (Mobile) */}
      <footer className="rv-playerbar">
        <div className="rv-bar-scrubber">
          <div className="rv-bar-scrubber-fill" style={{ width: `${pct}%` }} />
          {track && (
            <input
              type="range"
              min={0}
              max={Math.max(1, player.duration)}
              value={Math.min(player.duration || 1, player.currentTime)}
              onChange={(e) => player.seekTo(Number(e.target.value))}
              aria-label="Seek timeline"
              className="rv-bar-scrubber-input"
            />
          )}
        </div>

        <div className="rv-bar-body">
          {/* Desktop Left Transport + Time (hidden cleanly on mobile Android pill) */}
          <div className="rv-bar-left-transport rv-desktop-only">
            <button
              type="button"
              className="rv-bar-ico-btn"
              onClick={() => void player.prevTrack()}
              disabled={!track}
              aria-label="Previous track"
              title="Previous"
            >
              <PrevIcon size={21} />
            </button>
            <button
              type="button"
              className="rv-bar-play"
              onClick={() => void player.togglePlay()}
              disabled={!track}
              aria-label={player.isPlaying ? 'Pause' : 'Play'}
            >
              {player.isLoadingStream ? (
                <span className="rv-spin-dot" />
              ) : player.isPlaying ? (
                <PauseIcon size={19} />
              ) : (
                <span style={{ display: 'inline-flex', transform: 'translateX(1px)' }}>
                  <PlayIcon size={19} />
                </span>
              )}
            </button>
            <button
              type="button"
              className="rv-bar-ico-btn"
              onClick={() => void player.nextTrack(true)}
              disabled={!track}
              aria-label="Next track"
              title="Next"
            >
              <NextIcon size={21} />
            </button>
            <span className="rv-bar-timer rv-desktop-only">
              {track ? `${formatTime(player.currentTime)} / ${formatTime(player.duration)}` : '0:00 / 0:00'}
            </span>
          </div>

          {/* Center Track Info + Like + Radio */}
          <div className="rv-bar-center">
            {track ? (
              <>
                <div
                  className="rv-bar-track-click"
                  onClick={() => setWatchOpen((o) => !o)}
                  title={watchOpen ? 'Minimize player view' : 'Open Up Next, Lyrics & Related'}
                >
                  <img
                    src={track.artworkUrl || '/icons/icon-192.png'}
                    alt=""
                    width={46}
                    height={46}
                    className="rv-row-art"
                    onLoad={fallbackYtPlaceholderOnLoad}
                    onError={fallbackArtworkOnError}
                  />
                  <div className="rv-row-meta">
                    <div className="rv-row-title">{track.title}</div>
                    <div className="rv-row-sub">
                      {track.artist}
                      {track.album ? ` · ${track.album}` : ''}
                    </div>
                  </div>
                </div>
                <button
                  type="button"
                  className={`rv-bar-ico-btn rv-desktop-only ${likedIds.has(track.id) ? 'active' : ''}`}
                  onClick={() => void player.toggleLike(track)}
                  aria-label={likedIds.has(track.id) ? 'Unlike track' : 'Like track'}
                >
                  <HeartIcon size={18} filled={likedIds.has(track.id)} />
                </button>
                <button
                  type="button"
                  className="rv-bar-ico-btn rv-desktop-only"
                  onClick={() => void player.startTrackRadio(track)}
                  title="Start Song Radio"
                  aria-label="Start Song Radio"
                  style={{ color: 'var(--rv-accent-bright)' }}
                >
                  <RadioIcon size={18} />
                </button>
              </>
            ) : (
              <div className="rv-muted">Pick any track to start Radio</div>
            )}
          </div>

          {/* Right Utility Controls + Watch Drawer Chevron */}
          <div className="rv-bar-right-utils">
            {/* Android Pill Right Action Cluster on Mobile: Like | Prev | White Play Circle */}
            <div className="rv-mobile-bar-actions">
              {track && (
                <button
                  type="button"
                  className={`rv-bar-ico-btn ${likedIds.has(track.id) ? 'active' : ''}`}
                  onClick={() => void player.toggleLike(track)}
                  aria-label={likedIds.has(track.id) ? 'Unlike track' : 'Like track'}
                >
                  <HeartIcon size={19} filled={likedIds.has(track.id)} />
                </button>
              )}
              <button
                type="button"
                className="rv-bar-ico-btn"
                onClick={() => void player.prevTrack()}
                disabled={!track}
                aria-label="Previous track"
              >
                <PrevIcon size={21} />
              </button>
              <button
                type="button"
                className="rv-bar-play"
                onClick={() => void player.togglePlay()}
                disabled={!track}
                aria-label={player.isPlaying ? 'Pause' : 'Play'}
              >
                {player.isLoadingStream ? (
                  <span className="rv-spin-dot" />
                ) : player.isPlaying ? (
                  <PauseIcon size={18} />
                ) : (
                  <PlayIcon size={18} />
                )}
              </button>
            </div>

            <div className="rv-vol-wrap rv-desktop-only">
              <button
                type="button"
                className="rv-bar-ico-btn"
                onClick={handleToggleMute}
                aria-label={player.volume > 0 ? 'Mute' : 'Unmute'}
              >
                <VolumeIcon size={18} muted={player.volume <= 0.01} />
              </button>
              <input
                type="range"
                min={0}
                max={1}
                step={0.02}
                value={player.volume}
                onChange={(e) => player.setVolume(Number(e.target.value))}
                aria-label="Volume"
                className="rv-vol-range"
              />
            </div>

            <button
              type="button"
              className={`rv-bar-ico-btn rv-desktop-only ${player.repeatMode !== 'off' ? 'active' : ''}`}
              onClick={() =>
                player.setRepeatMode((m) => (m === 'off' ? 'all' : m === 'all' ? 'one' : 'off'))
              }
              title={`Repeat: ${player.repeatMode}`}
              aria-label={`Repeat mode: ${player.repeatMode}`}
            >
              <RepeatIcon size={18} one={player.repeatMode === 'one'} />
            </button>

            <button
              type="button"
              className={`rv-bar-ico-btn rv-desktop-only ${player.shuffle ? 'active' : ''}`}
              onClick={() => player.setShuffle((s) => !s)}
              title="Toggle shuffle"
              aria-label="Toggle shuffle"
            >
              <ShuffleIcon size={18} />
            </button>

            {track && (
              <button
                type="button"
                className={`rv-bar-ico-btn rv-desktop-only ${watchOpen ? 'active' : ''}`}
                onClick={() => setWatchOpen((o) => !o)}
                aria-label={watchOpen ? 'Close player view' : 'Open player view'}
                title={watchOpen ? 'Close Watch View' : 'Open Up Next / Lyrics / Related'}
                style={{
                  transform: watchOpen ? 'rotate(180deg)' : 'none',
                  transitionProperty: 'transform',
                  transitionDuration: '180ms',
                }}
              >
                <ChevronUpIcon size={20} />
              </button>
            )}
          </div>
        </div>
      </footer>

      {/* Mobile Bottom Navigation (matches Android _ObsidianBottomNav with web-supported tabs) */}
      <nav className="rv-bottom-nav" aria-label="Mobile navigation">
        {(
          [
            ['home', 'Home', HomeIcon],
            ['search', 'Search', SearchIcon],
            ['library', 'Library', LibraryIcon],
            ['history', 'History', HistoryIcon],
            ['jam', 'Jam', JamIcon],
          ] as const
        ).map(([id, label, Icon]) => (
          <button
            key={id}
            type="button"
            onClick={() => {
              setTab(id);
              setWatchOpen(false);
            }}
            className={`rv-bnav-btn ${tab === id && !watchOpen ? 'active' : ''}`}
          >
            <Icon size={20} active={tab === id && !watchOpen} />
            <span>{label}</span>
          </button>
        ))}
      </nav>

      <style jsx>{`
        :global(*),
        :global(*::before),
        :global(*::after) {
          box-sizing: border-box;
        }
        :global(svg) {
          flex-shrink: 0;
        }
        .rv-shell {
          --rv-bg: #090b10;
          --rv-surface: #0f131b;
          --rv-accent: #7c5cff;
          --rv-accent-bright: #a78bfa;
          --rv-accent-glow: rgba(124, 92, 255, 0.24);
          height: 100dvh;
          display: flex;
          flex-direction: column;
          background:
            radial-gradient(ellipse 68% 40% at 45% 0%, var(--rv-accent-glow), transparent 72%),
            var(--rv-bg);
          color: #f4f5f7;
          overflow: hidden;
        }

        /* Sticky Full-Width Top Bar */
        .rv-topbar {
          height: 60px;
          flex-shrink: 0;
          z-index: 30;
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 16px;
          padding: 0 16px;
          background: color-mix(in srgb, var(--rv-bg) 94%, transparent);
          backdrop-filter: blur(18px);
          border-bottom: 1px solid rgba(255, 255, 255, 0.08);
        }
        .rv-topbar-brand {
          display: flex;
          align-items: center;
          gap: 10px;
          flex-shrink: 0;
        }
        .rv-icon-circle-btn {
          width: 38px;
          height: 38px;
          flex-shrink: 0;
          border-radius: 999px;
          border: none;
          background: transparent;
          color: #f4f5f7;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
        }
        .rv-icon-circle-btn:hover {
          background: rgba(255, 255, 255, 0.08);
        }
        .rv-brand-btn {
          display: inline-flex;
          align-items: center;
          gap: 9px;
          border: none;
          background: transparent;
          color: #f4f5f7;
          cursor: pointer;
          padding: 2px 4px;
        }
        .rv-logo {
          width: 30px;
          height: 30px;
          flex-shrink: 0;
          display: block;
          border-radius: 8px;
          object-fit: cover;
          outline: 1px solid rgba(255, 255, 255, 0.12);
          outline-offset: -1px;
        }
        .rv-brand-title {
          font-size: 18px;
          font-weight: 800;
          letter-spacing: -0.02em;
        }
        .rv-top-search-wrap {
          flex: 1;
          max-width: 480px;
          min-width: 140px;
        }
        .rv-top-search-field {
          display: flex;
          align-items: center;
          gap: 9px;
          padding: 0 12px;
          height: 38px;
          border-radius: 10px;
          background: #141923;
          border: 1px solid rgba(255, 255, 255, 0.1);
          color: rgba(244, 245, 247, 0.65);
        }
        .rv-top-search-field:focus-within {
          border-color: var(--rv-accent);
          background: #161b26;
        }
        .rv-top-search-input {
          flex: 1;
          min-width: 0;
          border: none;
          background: transparent;
          color: #f4f5f7;
          font-size: 13.5px;
          outline: none;
        }
        .rv-search-clear-x {
          border: none;
          background: transparent;
          color: rgba(244, 245, 247, 0.65);
          cursor: pointer;
          display: inline-flex;
          padding: 4px;
        }
        .rv-topbar-actions {
          display: flex;
          align-items: center;
          gap: 10px;
          flex-shrink: 0;
        }
        .rv-avatar-badge {
          position: relative;
          width: 34px;
          height: 34px;
          border-radius: 999px;
          background: #c5a3e0;
          color: #0a0d14;
          font-weight: 800;
          font-size: 14px;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          border: none;
          cursor: pointer;
        }
        .rv-online-dot {
          position: absolute;
          right: -1px;
          bottom: -1px;
          width: 9px;
          height: 9px;
          border-radius: 999px;
          background: #93e8ae;
          border: 1.5px solid #090b10;
        }
        .rv-jam-live-pill {
          padding: 6px 12px;
          border-radius: 999px;
          border: 1px solid rgba(147, 232, 174, 0.45);
          background: rgba(147, 232, 174, 0.12);
          color: #93e8ae;
          font-size: 11.5px;
          font-weight: 700;
          cursor: pointer;
        }

        /* Main Split: Sidebar + Scrollable Content */
        .rv-workspace {
          flex: 1;
          min-height: 0;
          display: flex;
        }
        .rv-sidebar {
          width: 230px;
          flex-shrink: 0;
          padding: 12px 10px 88px;
          border-right: 1px solid rgba(255, 255, 255, 0.08);
          background: var(--rv-surface);
          display: flex;
          flex-direction: column;
          gap: 10px;
          overflow-y: auto;
          transition-property: width;
          transition-duration: 160ms;
        }
        .rv-sidebar.collapsed {
          width: 72px;
          align-items: center;
        }
        .rv-sidebar.collapsed .rv-nav-label {
          display: none;
        }
        .rv-sidebar.collapsed .rv-nav-btn {
          justify-content: center;
          width: 46px;
          height: 46px;
          padding: 0;
        }
        .rv-side-nav {
          display: grid;
          gap: 4px;
        }
        .rv-nav-btn {
          display: flex;
          align-items: center;
          gap: 14px;
          text-align: left;
          background: transparent;
          border: 1px solid transparent;
          color: rgba(244, 245, 247, 0.72);
          padding: 10px 13px;
          border-radius: 10px;
          font-size: 14px;
          font-weight: 600;
          cursor: pointer;
        }
        .rv-nav-btn:hover {
          background: rgba(255, 255, 255, 0.06);
          color: #f4f5f7;
        }
        .rv-nav-btn.active {
          background: var(--rv-accent-glow);
          border-color: var(--rv-accent-bright);
          color: #fff;
        }
        .rv-nav-ico {
          display: inline-flex;
          flex-shrink: 0;
        }
        .rv-rail-divider {
          height: 1px;
          background: rgba(255, 255, 255, 0.08);
          margin: 4px 6px;
        }
        .rv-rail-playlists {
          display: grid;
          gap: 4px;
        }
        .rv-new-pl-pill {
          margin: 4px 4px 8px;
          padding: 9px 12px;
          border-radius: 999px;
          border: 1px solid rgba(255, 255, 255, 0.12);
          background: #161b26;
          color: #f4f5f7;
          font-size: 12.5px;
          font-weight: 600;
          cursor: pointer;
        }
        .rv-new-pl-pill:hover {
          background: rgba(255, 255, 255, 0.12);
        }
        .rv-rail-pl-item {
          text-align: left;
          background: transparent;
          border: none;
          border-radius: 9px;
          padding: 8px 10px;
          cursor: pointer;
          display: grid;
          gap: 2px;
          color: #f4f5f7;
        }
        .rv-rail-pl-item:hover,
        .rv-rail-pl-item.active {
          background: rgba(255, 255, 255, 0.07);
        }
        .rv-rail-pl-title {
          font-size: 13px;
          font-weight: 600;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .rv-rail-pl-sub {
          font-size: 11px;
          color: rgba(244, 245, 247, 0.52);
        }

        /* Center Content Canvas */
        .rv-main {
          flex: 1;
          min-width: 0;
          overflow-y: auto;
        }
        .rv-content-inner {
          padding: 18px 28px 106px;
          max-width: 1420px;
          width: 100%;
          box-sizing: border-box;
        }
        .rv-mood-strip {
          display: flex;
          align-items: center;
          gap: 8px;
          overflow-x: auto;
          scrollbar-width: none;
          margin-bottom: 22px;
        }
        .rv-mood-strip::-webkit-scrollbar {
          display: none;
        }
        .rv-mood-pill {
          flex-shrink: 0;
          height: 34px;
          padding: 0 15px;
          border-radius: 10px;
          border: 1px solid rgba(255, 255, 255, 0.09);
          background: #141923;
          color: rgba(244, 245, 247, 0.78);
          font-size: 12.5px;
          font-weight: 600;
          cursor: pointer;
        }
        .rv-mood-pill.active {
          background: var(--rv-accent);
          border-color: var(--rv-accent-bright);
          color: #fff;
        }
        .rv-section-head {
          display: flex;
          align-items: flex-end;
          justify-content: space-between;
          gap: 12px;
          margin-bottom: 14px;
        }
        .rv-head-controls {
          display: flex;
          align-items: center;
          gap: 8px;
        }
        .rv-carousel-arrow {
          width: 34px;
          height: 34px;
          flex-shrink: 0;
          border-radius: 999px;
          border: 1px solid rgba(255, 255, 255, 0.14);
          background: #121620;
          color: #f4f5f7;
          font-size: 18px;
          line-height: 1;
          cursor: pointer;
        }
        .rv-carousel-arrow:hover {
          background: #1c2231;
        }
        .rv-eyebrow {
          font-size: 10.5px;
          font-weight: 700;
          letter-spacing: 0.14em;
          color: var(--rv-accent-bright);
          margin-bottom: 3px;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .rv-section-title {
          font-size: 22px;
          font-weight: 800;
          margin: 0;
          letter-spacing: -0.02em;
        }
        .rv-playall-pill {
          background: #121620;
          border: 1px solid rgba(255, 255, 255, 0.15);
          color: #f4f5f7;
          border-radius: 999px;
          padding: 7px 15px;
          font-size: 12.5px;
          font-weight: 600;
          cursor: pointer;
        }

        /* YouTube Music Web Quick Picks: 4 rows per column horizontal scrolling grid */
        .rv-ytm-quickpicks {
          display: grid;
          grid-auto-flow: column;
          grid-template-rows: repeat(4, minmax(0, auto));
          grid-auto-columns: minmax(300px, 32%);
          gap: 4px 16px;
          overflow-x: auto;
          scrollbar-width: thin;
          padding-bottom: 6px;
        }

        .rv-hstrip {
          display: flex;
          align-items: flex-start;
          gap: 14px;
          overflow-x: auto;
          padding-bottom: 6px;
          scrollbar-width: thin;
        }
        .rv-grid {
          display: grid;
          grid-template-columns: repeat(auto-fill, minmax(168px, 1fr));
          align-items: start;
          gap: 14px;
        }

        /* Slide-Up Watch Overlay (sits above 72px bottom player bar) */
        .rv-watch-overlay {
          position: fixed;
          top: 60px;
          left: 0;
          right: 0;
          bottom: 72px;
          z-index: 35;
          background:
            radial-gradient(circle at 28% 24%, var(--rv-accent-glow), transparent 56%),
            linear-gradient(180deg, var(--rv-surface) 0%, var(--rv-bg) 100%);
          padding: 24px 32px;
          overflow-y: auto;
        }
        .rv-watch-eyebrow-row {
          display: flex;
          align-items: center;
          gap: 8px;
          margin-bottom: 4px;
          min-width: 0;
        }
        .rv-format-badge {
          display: inline-flex;
          align-items: center;
          padding: 2px 7px;
          border-radius: 6px;
          font-size: 9.5px;
          font-weight: 800;
          letter-spacing: 0.06em;
          color: #f4f5f7;
          background: var(--rv-accent-glow);
          border: 1px solid var(--rv-accent-bright);
          flex-shrink: 0;
          white-space: nowrap;
        }
        .rv-watch-grid {
          max-width: 1260px;
          height: 100%;
          margin: 0 auto;
          display: grid;
          grid-template-columns: 1.12fr 0.88fr;
          gap: 32px;
          align-items: center;
        }
        .rv-watch-stage {
          display: flex;
          flex-direction: column;
          align-items: center;
          gap: 18px;
          min-width: 0;
        }
        .rv-watch-art-wrap {
          position: relative;
          width: min(410px, 48vh, 80vw);
          aspect-ratio: 1 / 1;
          flex-shrink: 0;
          border-radius: 16px;
          overflow: hidden;
          background: #161b26;
          box-shadow: 0 24px 60px rgba(0, 0, 0, 0.65);
          outline: 1px solid rgba(255, 255, 255, 0.12);
          outline-offset: -1px;
        }
        .rv-watch-cover {
          position: absolute;
          inset: 0;
          width: 100%;
          height: 100%;
          max-width: 100%;
          max-height: 100%;
          object-fit: cover;
          display: block;
        }
        .rv-watch-meta {
          width: min(410px, 80vw);
          display: flex;
          align-items: flex-end;
          justify-content: space-between;
          gap: 12px;
        }
        .rv-watch-title {
          font-size: 22px;
          font-weight: 800;
          line-height: 1.2;
        }
        .rv-watch-artist {
          font-size: 14px;
          color: rgba(244, 245, 247, 0.72);
          margin-top: 3px;
        }
        .rv-watch-meta-actions {
          display: flex;
          gap: 8px;
          flex-shrink: 0;
        }
        .rv-squircle-btn {
          width: 38px;
          height: 38px;
          flex-shrink: 0;
          border-radius: 11px;
          background: rgba(22, 27, 38, 0.92);
          border: 1px solid rgba(255, 255, 255, 0.13);
          color: #f4f5f7;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
        }
        .rv-squircle-btn.liked {
          background: var(--rv-accent-glow);
          border-color: var(--rv-accent-bright);
          color: var(--rv-accent-bright);
        }
        .rv-watch-speed-row {
          display: flex;
          gap: 8px;
        }
        .rv-mini-pill {
          background: #161b26;
          border: 1px solid rgba(255, 255, 255, 0.1);
          color: rgba(244, 245, 247, 0.72);
          border-radius: 8px;
          padding: 4px 10px;
          font-size: 11.5px;
          font-weight: 600;
          font-variant-numeric: tabular-nums;
          cursor: pointer;
        }
        .rv-mini-pill.active {
          background: var(--rv-accent);
          border-color: var(--rv-accent-bright);
          color: #fff;
        }

        .rv-watch-panel {
          height: min(620px, 100%);
          width: 100%;
          min-width: 0;
          background: rgba(15, 19, 27, 0.88);
          border: 1px solid rgba(255, 255, 255, 0.09);
          border-radius: 18px;
          display: flex;
          flex-direction: column;
          min-height: 260px;
          overflow: hidden;
        }
        .rv-watch-tabs {
          display: grid;
          grid-template-columns: repeat(3, 1fr);
          border-bottom: 1px solid rgba(255, 255, 255, 0.08);
          flex-shrink: 0;
        }
        .rv-watch-tab {
          background: transparent;
          border: none;
          border-bottom: 2px solid transparent;
          color: rgba(244, 245, 247, 0.62);
          padding: 13px 8px;
          font-size: 12px;
          font-weight: 700;
          letter-spacing: 0.06em;
          cursor: pointer;
        }
        .rv-watch-tab.active {
          color: #f4f5f7;
          border-bottom-color: var(--rv-accent-bright);
        }
        .rv-watch-panel-body {
          flex: 1;
          min-width: 0;
          overflow-y: auto;
          overflow-x: hidden;
          padding: 12px 14px;
        }
        .rv-upnext-bar {
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 10px;
          padding-bottom: 10px;
          margin-bottom: 8px;
          border-bottom: 1px solid rgba(255, 255, 255, 0.07);
          font-size: 12.5px;
          color: rgba(244, 245, 247, 0.72);
        }
        .rv-upnext-src {
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .rv-autoplay-toggle {
          display: inline-flex;
          align-items: center;
          gap: 7px;
          font-weight: 600;
          color: #f4f5f7;
          flex-shrink: 0;
          cursor: pointer;
        }
        .rv-radio-divider {
          font-size: 10.5px;
          font-weight: 700;
          letter-spacing: 0.1em;
          text-transform: uppercase;
          color: var(--rv-accent-bright);
          padding: 10px 8px 4px;
        }
        .rv-q-list {
          display: grid;
          grid-template-columns: minmax(0, 1fr);
          min-width: 0;
          gap: 3px;
        }
        .rv-q-row {
          display: flex;
          align-items: center;
          gap: 6px;
          min-width: 0;
          width: 100%;
          overflow: hidden;
          border-radius: 10px;
          border: 1px solid transparent;
        }
        .rv-q-row.current {
          background: var(--rv-accent-glow);
          border-color: var(--rv-accent-bright);
        }
        .rv-q-main {
          flex: 1;
          min-width: 0;
          display: flex;
          align-items: center;
          gap: 10px;
          text-align: left;
          background: transparent;
          border: none;
          color: #f4f5f7;
          padding: 6px 8px;
          cursor: pointer;
        }
        .rv-q-art-wrap {
          position: relative;
          width: 40px;
          height: 40px;
          flex-shrink: 0;
          border-radius: 8px;
          overflow: hidden;
          background: #161b26;
        }
        .rv-q-art {
          width: 40px;
          height: 40px;
          max-width: 100%;
          max-height: 100%;
          object-fit: cover;
          display: block;
        }
        .rv-q-eq {
          position: absolute;
          inset: 0;
          background: rgba(0, 0, 0, 0.55);
          display: flex;
          align-items: center;
          justify-content: center;
        }
        .rv-q-title {
          font-size: 13px;
          font-weight: 600;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .rv-q-sub {
          font-size: 11.5px;
          color: rgba(244, 245, 247, 0.58);
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .rv-q-remove {
          width: 30px;
          height: 30px;
          flex-shrink: 0;
          margin-right: 4px;
          border-radius: 8px;
          border: none;
          background: transparent;
          color: rgba(244, 245, 247, 0.45);
          cursor: pointer;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          opacity: 0.45;
        }
        .rv-q-row:hover .rv-q-remove {
          opacity: 1;
          color: #f4f5f7;
        }
        .rv-lyrics-panel {
          display: grid;
          gap: 6px;
        }
        .rv-lyric-line {
          text-align: left;
          background: transparent;
          border: 1px solid transparent;
          padding: 8px 11px;
          border-radius: 12px;
          color: #f4f5f7;
          font-size: 14.5px;
          font-weight: 500;
          line-height: 1.32;
          transition-property: color, background-color, border-color, opacity, text-shadow, font-size;
          transition-duration: 180ms;
          cursor: pointer;
        }
        .rv-lyric-line.active {
          background: var(--rv-accent-glow);
          border-color: var(--rv-accent-bright);
          color: #ffffff;
          font-size: 17px;
          font-weight: 800;
          opacity: 1;
          text-shadow:
            0 0 14px var(--rv-accent-bright),
            0 0 28px var(--rv-accent-glow);
        }
        @media (prefers-reduced-motion: reduce) {
          .rv-lyric-line {
            transition: none;
          }
        }
        .rv-plain-lyrics {
          white-space: pre-wrap;
          font-family: inherit;
          font-size: 13.5px;
          line-height: 1.65;
          margin: 0;
        }

        /* Persistent Full-Width Edge-to-Edge 72px Player Bar */
        .rv-playerbar {
          position: fixed;
          left: 0;
          right: 0;
          bottom: 0;
          height: 72px;
          z-index: 45;
          background: color-mix(in srgb, var(--rv-surface) 97%, transparent);
          backdrop-filter: blur(20px);
          border-top: 1px solid rgba(255, 255, 255, 0.08);
          display: flex;
          flex-direction: column;
        }
        .rv-bar-scrubber {
          position: relative;
          height: 3px;
          width: 100%;
          background: rgba(255, 255, 255, 0.12);
          transition-property: height;
          transition-duration: 120ms;
        }
        .rv-bar-scrubber:hover {
          height: 6px;
        }
        .rv-bar-scrubber-fill {
          height: 100%;
          background: var(--rv-accent);
          pointer-events: none;
        }
        .rv-bar-scrubber-input {
          position: absolute;
          left: 0;
          right: 0;
          top: -7px;
          height: 16px;
          width: 100%;
          margin: 0;
          opacity: 0;
          cursor: pointer;
        }
        .rv-bar-body {
          flex: 1;
          display: grid;
          grid-template-columns: 1fr minmax(200px, 1.4fr) 1fr;
          align-items: center;
          padding: 0 16px;
          gap: 12px;
        }
        .rv-bar-left-transport {
          display: flex;
          align-items: center;
          gap: 8px;
        }
        .rv-bar-timer {
          margin-left: 8px;
          font-size: 12px;
          color: rgba(244, 245, 247, 0.62);
          font-variant-numeric: tabular-nums;
        }
        .rv-bar-center {
          display: flex;
          align-items: center;
          justify-content: center;
          gap: 10px;
          min-width: 0;
        }
        .rv-bar-track-click {
          display: flex;
          align-items: center;
          gap: 11px;
          min-width: 0;
          cursor: pointer;
        }
        .rv-bar-right-utils {
          display: flex;
          align-items: center;
          justify-content: flex-end;
          gap: 6px;
        }
        .rv-vol-wrap {
          display: flex;
          align-items: center;
          gap: 4px;
        }
        .rv-vol-range {
          width: 82px;
          accent-color: var(--rv-accent-bright);
          cursor: pointer;
        }
        .rv-bar-ico-btn {
          width: 36px;
          height: 36px;
          flex-shrink: 0;
          border-radius: 999px;
          border: none;
          background: transparent;
          color: #f4f5f7;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
        }
        .rv-bar-ico-btn:hover {
          background: rgba(255, 255, 255, 0.08);
        }
        .rv-bar-ico-btn:disabled {
          opacity: 0.35;
          cursor: default;
        }
        .rv-bar-ico-btn.active {
          color: var(--rv-accent-bright);
        }
        .rv-bar-play {
          width: 38px;
          height: 38px;
          flex-shrink: 0;
          border-radius: 999px;
          border: none;
          background: #f4f5f7;
          color: #090b10;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
        }
        .rv-bar-play:disabled {
          opacity: 0.38;
        }
        .rv-spin-dot {
          width: 16px;
          height: 16px;
          border-radius: 999px;
          border: 2px solid currentColor;
          border-top-color: transparent;
          display: inline-block;
          animation: rvSpin 0.7s linear infinite;
        }
        @keyframes rvSpin {
          to {
            transform: rotate(360deg);
          }
        }
        .rv-row-art {
          width: 46px;
          height: 46px;
          max-width: 46px;
          max-height: 46px;
          display: block;
          border-radius: 8px;
          object-fit: cover;
          flex-shrink: 0;
          background: #161b26;
          outline: 1px solid rgba(255, 255, 255, 0.08);
          outline-offset: -1px;
        }
        .rv-row-meta {
          min-width: 0;
        }
        .rv-row-title {
          font-size: 13.5px;
          font-weight: 700;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .rv-row-sub {
          font-size: 12px;
          color: rgba(244, 245, 247, 0.65);
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }

        /* Shared Cards & Forms */
        .rv-ios-tip {
          display: flex;
          justify-content: space-between;
          align-items: center;
          gap: 10px;
          background: rgba(124, 92, 255, 0.15);
          border: 1px solid rgba(167, 139, 250, 0.35);
          border-radius: 12px;
          padding: 10px 12px;
          font-size: 12.5px;
          margin-bottom: 14px;
        }
        .rv-ios-tip button {
          background: transparent;
          border: none;
          color: #f4f5f7;
          cursor: pointer;
          display: inline-flex;
        }
        .rv-toast {
          display: flex;
          justify-content: space-between;
          align-items: center;
          gap: 12px;
          background: #161b26;
          border: 1px solid rgba(167, 139, 250, 0.45);
          padding: 9px 14px;
          border-radius: 12px;
          font-size: 12.5px;
          margin-bottom: 14px;
          cursor: pointer;
        }
        .rv-toast-dim {
          font-size: 11px;
          color: rgba(244, 245, 247, 0.5);
        }
        .rv-input {
          flex: 1;
          min-width: 0;
          padding: 11px 13px;
          border-radius: 12px;
          border: 1px solid rgba(255, 255, 255, 0.14);
          background: #121620;
          color: #f4f5f7;
          font-size: 14px;
          outline: none;
        }
        .rv-chip-btn {
          background: #161b26;
          border: 1px solid rgba(255, 255, 255, 0.12);
          color: #f4f5f7;
          padding: 7px 13px;
          border-radius: 10px;
          font-size: 12.5px;
          font-weight: 600;
          cursor: pointer;
        }
        .rv-accent-chip,
        .rv-accent-btn {
          background: var(--rv-accent);
          border: 1px solid var(--rv-accent-bright);
          color: #fff;
          padding: 9px 15px;
          border-radius: 10px;
          font-size: 13px;
          font-weight: 700;
          white-space: nowrap;
          flex-shrink: 0;
          cursor: pointer;
        }
        .rv-appearance-card {
          display: flex;
          flex-direction: column;
          align-items: stretch;
          gap: 14px;
          width: 100%;
          max-width: 600px;
          background: var(--rv-surface);
          border: 1px solid rgba(255, 255, 255, 0.09);
          border-radius: 16px;
          padding: 15px;
        }
        .rv-setting-row {
          display: flex;
          align-items: center;
          justify-content: space-between;
          width: 100%;
          min-width: 0;
          text-align: left;
          gap: 14px;
        }
        .rv-setting-title {
          font-size: 14px;
          font-weight: 600;
          color: #f4f5f7;
        }
        .rv-setting-divider {
          height: 1px;
          background: rgba(255, 255, 255, 0.08);
        }
        .rv-switch-btn {
          position: relative;
          width: 44px;
          height: 26px;
          border-radius: 999px;
          border: 1px solid rgba(255, 255, 255, 0.16);
          background: #1a2030;
          padding: 2px;
          flex-shrink: 0;
          cursor: pointer;
          transition-property: background-color, border-color;
          transition-duration: 150ms;
        }
        .rv-switch-btn.on {
          background: var(--rv-accent);
          border-color: var(--rv-accent-bright);
        }
        .rv-switch-thumb {
          display: block;
          width: 20px;
          height: 20px;
          border-radius: 999px;
          background: #f4f5f7;
          transform: translateX(0);
          transition-property: transform;
          transition-duration: 150ms;
        }
        .rv-switch-btn.on .rv-switch-thumb {
          transform: translateX(18px);
        }
        .rv-accent-swatches {
          display: flex;
          flex-wrap: wrap;
          gap: 8px;
        }
        .rv-swatch-pill {
          display: inline-flex;
          align-items: center;
          gap: 7px;
          padding: 6px 11px;
          border-radius: 999px;
          border: 1px solid rgba(255, 255, 255, 0.12);
          color: rgba(244, 245, 247, 0.85);
          font-size: 12px;
          font-weight: 600;
          cursor: pointer;
        }
        .rv-swatch-pill.active {
          color: #fff;
          font-weight: 700;
        }
        .rv-swatch-dot {
          width: 12px;
          height: 12px;
          border-radius: 999px;
          flex-shrink: 0;
        }
        .rv-list {
          display: grid;
          grid-template-columns: minmax(0, 1fr);
          min-width: 0;
          gap: 4px;
        }
        .rv-card-banner {
          display: flex;
          justify-content: space-between;
          align-items: center;
          gap: 12px;
          background: #0f131b;
          border: 1px solid rgba(255, 255, 255, 0.09);
          border-radius: 16px;
          padding: 15px;
          margin-bottom: 14px;
        }
        .rv-auth-card {
          max-width: 420px;
          display: grid;
          gap: 10px;
          background: #0f131b;
          border: 1px solid rgba(255, 255, 255, 0.1);
          border-radius: 16px;
          padding: 16px;
        }
        .rv-create-pl {
          display: flex;
          gap: 8px;
          margin-bottom: 16px;
        }
        .rv-liked-hero {
          display: flex;
          align-items: center;
          gap: 14px;
          padding: 14px 16px;
          border-radius: 16px;
          background: linear-gradient(135deg, rgba(124, 92, 255, 0.24), rgba(236, 72, 153, 0.14));
          border: 1px solid rgba(167, 139, 250, 0.34);
          cursor: pointer;
        }
        .rv-liked-heart-badge {
          width: 48px;
          height: 48px;
          border-radius: 14px;
          background: linear-gradient(135deg, var(--rv-accent), #ec4899);
          display: flex;
          align-items: center;
          justify-content: center;
          color: #fff;
          flex-shrink: 0;
        }
        .rv-pl-grid {
          display: grid;
          grid-template-columns: repeat(auto-fill, minmax(154px, 1fr));
          align-items: start;
          gap: 12px;
        }
        .rv-pl-card {
          box-sizing: border-box;
          min-width: 0;
          width: 100%;
          text-align: left;
          background: #10131b;
          border: 1px solid rgba(255, 255, 255, 0.08);
          border-radius: 14px;
          padding: 8px;
          color: #f4f5f7;
          cursor: pointer;
          display: grid;
          grid-template-columns: minmax(0, 1fr);
          grid-template-rows: auto auto auto;
          align-content: start;
          gap: 6px;
          overflow: hidden;
        }
        .rv-pl-art-wrap {
          position: relative;
          display: block;
          width: 100%;
          min-width: 0;
          aspect-ratio: 1 / 1;
          border-radius: 10px;
          overflow: hidden;
          background: #161b26;
        }
        .rv-pl-art {
          position: absolute;
          inset: 0;
          width: 100%;
          height: 100%;
          max-width: 100%;
          max-height: 100%;
          object-fit: cover;
          display: block;
        }
        .rv-pl-art-placeholder {
          width: 100%;
          height: 100%;
          display: flex;
          align-items: center;
          justify-content: center;
          color: var(--rv-accent-bright);
        }
        .rv-pl-name {
          font-weight: 700;
          font-size: 13.5px;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .rv-pl-header {
          display: flex;
          justify-content: space-between;
          align-items: center;
          margin: 10px 0 14px;
        }
        .rv-back-link {
          background: none;
          border: none;
          color: var(--rv-accent-bright);
          cursor: pointer;
          padding: 0;
          font-size: 13px;
          font-weight: 600;
        }
        .rv-jam-code {
          font-size: 24px;
          font-weight: 800;
          letter-spacing: 0.1em;
          color: #93e8ae;
          font-variant-numeric: tabular-nums;
        }
        .rv-muted {
          font-size: 12.5px;
          color: rgba(244, 245, 247, 0.56);
        }
        .rv-empty {
          padding: 28px;
          text-align: center;
          color: rgba(244, 245, 247, 0.54);
          font-size: 13.5px;
        }
        .rv-bottom-nav,
        .rv-mobile-topbar,
        .rv-mobile-search-box,
        .rv-mobile-subtabs,
        .rv-mobile-shuffle-fab,
        .rv-mobile-bar-actions,
        .rv-mobile-np-header,
        .rv-mobile-np-controls {
          display: none;
        }

        /* Mobile Chrome / Safari Portrait: Android APK UI */
        @media (max-width: 767px) {
          .rv-sidebar,
          .rv-desktop-only {
            display: none !important;
          }
          .rv-mobile-topbar {
            position: sticky;
            top: 0;
            z-index: 30;
            display: flex;
            align-items: center;
            gap: 12px;
            padding: calc(env(safe-area-inset-top, 0px) + 8px) 16px 8px;
            background: linear-gradient(
              180deg,
              color-mix(in srgb, var(--rv-bg) 96%, transparent) 0%,
              color-mix(in srgb, var(--rv-bg) 84%, transparent) 75%,
              transparent 100%
            );
            backdrop-filter: blur(14px);
            flex-shrink: 0;
          }
          .rv-mobile-mood-strip {
            flex: 1;
            min-width: 0;
            display: flex;
            gap: 8px;
            overflow-x: auto;
            scrollbar-width: none;
          }
          .rv-mobile-mood-strip::-webkit-scrollbar {
            display: none;
          }
          .rv-mobile-header-title {
            flex: 1;
            min-width: 0;
            font-size: 22px;
            font-weight: 700;
            letter-spacing: -0.02em;
            color: #f4f5f7;
            white-space: nowrap;
            overflow: hidden;
            text-overflow: ellipsis;
          }
          .rv-mobile-search-box {
            display: flex;
            align-items: center;
            gap: 9px;
            padding: 0 12px;
            height: 44px;
            border-radius: 14px;
            background: #141821;
            border: 1px solid rgba(255, 255, 255, 0.09);
            color: rgba(244, 245, 247, 0.65);
            margin-bottom: 14px;
          }
          .rv-mobile-subtabs {
            display: flex;
            gap: 8px;
            overflow-x: auto;
            margin-bottom: 14px;
            scrollbar-width: none;
          }
          .rv-lib-section {
            display: none;
          }
          .rv-lib-section.mobile-visible {
            display: block;
          }
          .rv-pl-grid {
            grid-template-columns: repeat(2, minmax(0, 1fr));
            gap: 10px;
          }
          .rv-content-inner {
            padding: 6px 14px calc(env(safe-area-inset-bottom, 0px) + 190px);
          }
          .rv-section-title {
            font-size: 18px;
          }
          .rv-ytm-quickpicks {
            grid-auto-columns: 88%;
            scroll-snap-type: x mandatory;
            scrollbar-width: none;
          }
          .rv-ytm-quickpicks::-webkit-scrollbar {
            display: none;
          }
          .rv-hstrip {
            gap: 10px;
          }
          .rv-grid {
            grid-template-columns: repeat(3, minmax(0, 1fr));
            gap: 10px;
          }

          /* Android Full-Screen Vertical NowPlayingSheet */
          .rv-watch-overlay {
            inset: 0;
            top: 0;
            bottom: 0;
            z-index: 60;
            padding: calc(env(safe-area-inset-top, 0px) + 8px) 18px calc(env(safe-area-inset-bottom, 0px) + 16px);
            background:
              radial-gradient(circle at 50% 20%, var(--rv-accent-glow), transparent 58%),
              linear-gradient(180deg, var(--rv-surface) 0%, var(--rv-bg) 100%);
          }
          .rv-watch-grid {
            grid-template-columns: minmax(0, 1fr);
            height: auto;
            gap: 16px;
            align-items: start;
          }
          .rv-watch-stage {
            gap: 12px;
            width: 100%;
          }
          .rv-mobile-np-header {
            display: flex;
            align-items: center;
            justify-content: space-between;
            width: 100%;
            gap: 8px;
          }
          .rv-mobile-np-ctx {
            font-size: 11px;
            font-weight: 700;
            letter-spacing: 0.12em;
            color: rgba(244, 245, 247, 0.72);
            white-space: nowrap;
            overflow: hidden;
            text-overflow: ellipsis;
          }
          .rv-watch-art-wrap {
            width: min(296px, 74vw, 35dvh);
            border-radius: 20px;
          }
          .rv-watch-meta {
            width: 100%;
          }
          .rv-watch-title {
            font-size: 20px;
          }
          .rv-mobile-np-controls {
            display: grid;
            gap: 10px;
            width: 100%;
          }
          .rv-mobile-np-seek {
            display: grid;
            gap: 5px;
          }
          .rv-mobile-seek-input {
            -webkit-appearance: none;
            appearance: none;
            width: 100%;
            height: 4px;
            border-radius: 999px;
            outline: none;
            cursor: pointer;
          }
          .rv-mobile-seek-input::-webkit-slider-thumb {
            -webkit-appearance: none;
            width: 14px;
            height: 14px;
            border-radius: 999px;
            background: #f4f5f7;
            box-shadow: 0 2px 6px rgba(0, 0, 0, 0.5);
          }
          .rv-mobile-np-times {
            display: flex;
            justify-content: space-between;
            font-size: 11.5px;
            color: rgba(244, 245, 247, 0.62);
            font-variant-numeric: tabular-nums;
          }
          .rv-mobile-np-transport {
            display: flex;
            align-items: center;
            justify-content: space-between;
            padding: 2px 4px;
          }
          .rv-mobile-np-play {
            width: 62px;
            height: 62px;
            border-radius: 999px;
            border: none;
            background: #f4f5f7;
            color: #090b10;
            display: inline-flex;
            align-items: center;
            justify-content: center;
            flex-shrink: 0;
            cursor: pointer;
            box-shadow: 0 8px 24px rgba(0, 0, 0, 0.45);
          }
          .rv-watch-panel {
            height: auto;
            min-height: 240px;
            max-height: 42dvh;
          }

          /* Floating Shuffle FAB (matches Android _GlobalShuffleFab) */
          .rv-mobile-shuffle-fab {
            position: fixed;
            right: 16px;
            bottom: calc(env(safe-area-inset-bottom, 0px) + 132px);
            z-index: 44;
            width: 50px;
            height: 50px;
            border-radius: 16px;
            border: none;
            background: var(--rv-accent);
            color: #fff;
            display: inline-flex;
            align-items: center;
            justify-content: center;
            box-shadow: 0 10px 24px var(--rv-accent-glow);
            cursor: pointer;
          }

          /* Floating Pill Mini PlayerBar (matches Android lib/widgets/player_bar.dart) */
          .rv-playerbar {
            left: 8px;
            right: 8px;
            bottom: calc(env(safe-area-inset-bottom, 0px) + 56px);
            height: 64px;
            border-radius: 18px;
            border: 1px solid rgba(255, 255, 255, 0.11);
            background: color-mix(in srgb, var(--rv-surface) 96%, transparent);
            box-shadow: 0 10px 28px rgba(0, 0, 0, 0.52);
            overflow: hidden;
          }
          .rv-bar-body {
            grid-template-columns: minmax(0, 1fr) auto;
            padding: 0 10px;
            gap: 8px;
          }
          .rv-bar-center {
            justify-content: flex-start;
          }
          .rv-mobile-bar-actions {
            display: inline-flex;
            align-items: center;
            gap: 2px;
            flex-shrink: 0;
          }
          .rv-bar-right-utils {
            gap: 0;
          }
          .rv-row-art {
            width: 44px;
            height: 44px;
            max-width: 44px;
            max-height: 44px;
            border-radius: 10px;
          }

          /* Translucent Obsidian Bottom Nav (matches Android _ObsidianBottomNav) */
          .rv-bottom-nav {
            position: fixed;
            left: 0;
            right: 0;
            bottom: 0;
            z-index: 46;
            height: calc(54px + env(safe-area-inset-bottom, 0px));
            padding-bottom: env(safe-area-inset-bottom, 0px);
            background: linear-gradient(
              180deg,
              transparent 0%,
              color-mix(in srgb, var(--rv-bg) 85%, transparent) 35%,
              color-mix(in srgb, var(--rv-bg) 98%, transparent) 100%
            );
            backdrop-filter: blur(12px);
            display: grid;
            grid-template-columns: repeat(5, 1fr);
          }
          .rv-bnav-btn {
            background: transparent;
            border: none;
            color: rgba(255, 255, 255, 0.65);
            font-size: 10.5px;
            font-weight: 500;
            display: flex;
            flex-direction: column;
            align-items: center;
            justify-content: center;
            gap: 2px;
            cursor: pointer;
          }
          .rv-bnav-btn.active {
            color: #ffffff;
            font-weight: 700;
          }
        }
      `}</style>
    </div>
  );
}

function SquareTrackCard({
  track,
  active,
  isPlaying,
  stripWidth,
  onPlay,
  onQueue,
}: {
  track: CloudTrack;
  active: boolean;
  isPlaying: boolean;
  stripWidth?: boolean;
  onPlay: () => void;
  onQueue: () => void;
}) {
  return (
    <div
      className={`rv-sq-card ${stripWidth ? 'rv-sq-card--strip' : ''} ${active ? 'active' : ''}`}
    >
      <div className="rv-sq-art-box" onClick={onPlay}>
        <img
          src={track.artworkUrl || '/icons/icon-192.png'}
          alt={track.title}
          className="rv-sq-art"
          onLoad={fallbackYtPlaceholderOnLoad}
          onError={fallbackArtworkOnError}
        />
        <div className={`rv-sq-hover-play ${active ? 'visible' : ''}`}>
          {active && isPlaying ? <EqualizerBars light /> : <PlayIcon size={17} />}
        </div>
      </div>
      <div className="rv-sq-meta-row">
        <div onClick={onPlay} style={{ minWidth: 0, flex: 1, cursor: 'pointer' }}>
          <div className="rv-sq-title" style={{ color: active ? 'var(--rv-accent-bright)' : '#f4f5f7' }}>
            {track.title}
          </div>
          <div className="rv-sq-sub">{track.artist}</div>
        </div>
        <button
          type="button"
          onClick={onQueue}
          className="rv-sq-add"
          title={`Add ${track.title} to queue`}
          aria-label={`Add ${track.title} to queue`}
        >
          <QueueAddIcon size={16} />
        </button>
      </div>
      <style jsx>{`
        .rv-sq-card {
          box-sizing: border-box;
          min-width: 0;
          width: 100%;
          background: #10131b;
          border: 1px solid rgba(255, 255, 255, 0.07);
          border-radius: 14px;
          padding: 7px;
          display: grid;
          grid-template-columns: minmax(0, 1fr);
          grid-template-rows: auto auto;
          align-content: start;
          gap: 8px;
          overflow: hidden;
          transition-property: background-color, border-color;
          transition-duration: 150ms;
        }
        .rv-sq-card--strip {
          width: 158px;
          min-width: 158px;
          max-width: 158px;
          flex-shrink: 0;
        }
        @media (max-width: 767px) {
          .rv-sq-card {
            padding: 5px;
            border-radius: 12px;
            gap: 6px;
          }
          .rv-sq-card--strip {
            width: 118px;
            min-width: 118px;
            max-width: 118px;
          }
        }
        .rv-sq-card:hover {
          background: #141925;
        }
        .rv-sq-card.active {
          background: var(--rv-accent-glow);
          border-color: var(--rv-accent-bright);
        }
        .rv-sq-art-box {
          position: relative;
          display: block;
          width: 100%;
          min-width: 0;
          aspect-ratio: 1 / 1;
          border-radius: 10px;
          overflow: hidden;
          background: #161b26;
          cursor: pointer;
          outline: 1px solid rgba(255, 255, 255, 0.08);
          outline-offset: -1px;
        }
        .rv-sq-art {
          position: absolute;
          inset: 0;
          width: 100%;
          height: 100%;
          max-width: 100%;
          max-height: 100%;
          object-fit: cover;
          display: block;
        }
        .rv-sq-hover-play {
          position: absolute;
          right: 8px;
          bottom: 8px;
          width: 34px;
          height: 34px;
          border-radius: 999px;
          background: rgba(9, 11, 16, 0.85);
          color: #fff;
          display: flex;
          align-items: center;
          justify-content: center;
          pointer-events: none;
          opacity: 0;
          transition-property: opacity, transform, background-color;
          transition-duration: 150ms;
        }
        .rv-sq-card:hover .rv-sq-hover-play,
        .rv-sq-hover-play.visible {
          opacity: 1;
        }
        .rv-sq-hover-play.visible {
          background: var(--rv-accent);
        }
        .rv-sq-meta-row {
          min-width: 0;
          display: flex;
          align-items: center;
          gap: 4px;
        }
        .rv-sq-title {
          font-size: 12.5px;
          font-weight: 600;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .rv-sq-sub {
          font-size: 11px;
          color: rgba(244, 245, 247, 0.54);
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .rv-sq-add {
          background: transparent;
          border: none;
          color: rgba(244, 245, 247, 0.56);
          width: 26px;
          height: 26px;
          border-radius: 8px;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
          flex-shrink: 0;
        }
      `}</style>
    </div>
  );
}

function TrackListRow({
  track,
  compact,
  active,
  isPlaying,
  liked,
  onPlay,
  onQueue,
  onToggleLike,
  onStartRadio,
  playlists,
  onAddToPlaylist,
}: {
  track: CloudTrack;
  compact?: boolean;
  active: boolean;
  isPlaying: boolean;
  liked: boolean;
  onPlay: () => void;
  onQueue: () => void;
  onToggleLike: () => void;
  onStartRadio?: () => void;
  playlists?: Array<{ id: string; name: string }>;
  onAddToPlaylist?: (playlistId: string) => void;
}) {
  return (
    <div className={`rv-trow ${active ? 'active' : ''}`}>
      <div className="rv-trow-art-wrap" onClick={onPlay}>
        <img
          src={track.artworkUrl || '/icons/icon-192.png'}
          alt=""
          width={48}
          height={48}
          className="rv-trow-art"
          onLoad={fallbackYtPlaceholderOnLoad}
          onError={fallbackArtworkOnError}
        />
        <div className={`rv-trow-hover-overlay ${active ? 'visible' : ''}`}>
          {active && isPlaying ? <EqualizerBars light /> : <PlayIcon size={17} />}
        </div>
      </div>

      <div className="rv-trow-meta" onClick={onPlay}>
        <div className="rv-trow-title" style={{ color: active ? 'var(--rv-accent-bright)' : '#f4f5f7' }}>
          {track.title}
        </div>
        <div className="rv-trow-sub">
          {!compact && track.album ? `${track.artist} · ${track.album}` : track.artist}
        </div>
      </div>

      <div className="rv-trow-actions">
        {!compact && playlists && playlists.length > 0 && onAddToPlaylist && (
          <select
            aria-label={`Add ${track.title} to playlist`}
            defaultValue=""
            onChange={(e) => {
              if (e.target.value) {
                onAddToPlaylist(e.target.value);
                e.target.value = '';
              }
            }}
            className="rv-trow-select"
          >
            <option value="">+ List</option>
            {playlists.map((pl) => (
              <option key={pl.id} value={pl.id} style={{ color: '#000' }}>
                {pl.name}
              </option>
            ))}
          </select>
        )}

        {onStartRadio && (
          <button
            type="button"
            onClick={onStartRadio}
            className="rv-trow-btn rv-hover-reveal"
            title={`Start Radio from ${track.title}`}
            aria-label={`Start Radio from ${track.title}`}
          >
            <RadioIcon size={16} />
          </button>
        )}

        <button
          type="button"
          onClick={onQueue}
          className="rv-trow-btn rv-hover-reveal"
          title={`Add ${track.title} to queue`}
          aria-label={`Add ${track.title} to queue`}
        >
          <QueueAddIcon size={17} />
        </button>

        <button
          type="button"
          onClick={onToggleLike}
          className={`rv-trow-btn ${liked ? 'liked' : ''}`}
          title={liked ? `Unlike ${track.title}` : `Like ${track.title}`}
          aria-label={liked ? `Unlike ${track.title}` : `Like ${track.title}`}
        >
          <HeartIcon size={17} filled={liked} />
        </button>
      </div>

      <style jsx>{`
        .rv-trow {
          display: flex;
          align-items: center;
          gap: 11px;
          min-width: 0;
          padding: 6px 8px;
          border-radius: 12px;
          border: 1px solid transparent;
          background: transparent;
          transition-property: background-color, border-color;
          transition-duration: 150ms;
        }
        .rv-sq-card--strip {
          width: 158px;
          min-width: 158px;
          max-width: 158px;
          flex-shrink: 0;
        }
        @media (max-width: 767px) {
          .rv-sq-card {
            padding: 5px;
            border-radius: 12px;
            gap: 6px;
          }
          .rv-sq-card--strip {
            width: 118px;
            min-width: 118px;
            max-width: 118px;
          }
        }
        .rv-trow:hover {
          background: rgba(255, 255, 255, 0.05);
        }
        .rv-trow.active {
          background: var(--rv-accent-glow);
          border-color: var(--rv-accent-bright);
        }
        .rv-trow-art-wrap {
          position: relative;
          width: 48px;
          height: 48px;
          flex-shrink: 0;
          border-radius: 8px;
          overflow: hidden;
          background: #161b26;
          cursor: pointer;
          outline: 1px solid rgba(255, 255, 255, 0.08);
          outline-offset: -1px;
        }
        .rv-trow-art {
          position: absolute;
          inset: 0;
          width: 100%;
          height: 100%;
          max-width: 100%;
          max-height: 100%;
          object-fit: cover;
          display: block;
        }
        .rv-trow-hover-overlay {
          position: absolute;
          inset: 0;
          background: rgba(0, 0, 0, 0.56);
          color: #fff;
          display: flex;
          align-items: center;
          justify-content: center;
          opacity: 0;
          transition-property: opacity;
          transition-duration: 140ms;
        }
        .rv-trow:hover .rv-trow-hover-overlay,
        .rv-trow-hover-overlay.visible {
          opacity: 1;
        }
        .rv-trow-meta {
          flex: 1;
          min-width: 0;
          cursor: pointer;
        }
        .rv-trow-title {
          font-size: 13.5px;
          font-weight: 600;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .rv-trow-sub {
          font-size: 12px;
          color: rgba(244, 245, 247, 0.62);
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
          margin-top: 2px;
        }
        .rv-trow-actions {
          display: flex;
          align-items: center;
          gap: 2px;
          flex-shrink: 0;
        }
        .rv-trow-select {
          background: #161b26;
          color: #f4f5f7;
          border: 1px solid rgba(255, 255, 255, 0.12);
          border-radius: 8px;
          padding: 4px 6px;
          font-size: 11px;
          max-width: 82px;
        }
        .rv-trow-btn {
          width: 32px;
          height: 32px;
          flex-shrink: 0;
          border-radius: 9px;
          border: none;
          background: transparent;
          color: rgba(244, 245, 247, 0.65);
          display: inline-flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
        }
        .rv-trow-btn:hover {
          background: rgba(255, 255, 255, 0.08);
          color: #f4f5f7;
        }
        .rv-trow-btn.liked {
          color: var(--rv-accent-bright);
        }
        @media (hover: hover) {
          .rv-hover-reveal {
            opacity: 0;
          }
          .rv-trow:hover .rv-hover-reveal {
            opacity: 1;
          }
        }
      `}</style>
    </div>
  );
}

function EqualizerBars({ light }: { light?: boolean }) {
  return (
    <span className="rv-eq" aria-hidden="true">
      <span style={{ background: light ? '#fff' : 'var(--rv-accent-bright)' }} />
      <span style={{ background: light ? '#fff' : 'var(--rv-accent-bright)' }} />
      <span style={{ background: light ? '#fff' : 'var(--rv-accent-bright)' }} />
      <style jsx>{`
        .rv-eq {
          display: inline-flex;
          align-items: flex-end;
          gap: 2px;
          height: 12px;
        }
        .rv-eq span {
          width: 2.5px;
          height: 100%;
          border-radius: 2px;
          animation: rvPulse 0.9s ease-in-out infinite alternate;
        }
        .rv-eq span:nth-child(2) {
          animation-delay: 0.2s;
        }
        .rv-eq span:nth-child(3) {
          animation-delay: 0.4s;
        }
        @keyframes rvPulse {
          0% {
            transform: scaleY(0.32);
          }
          100% {
            transform: scaleY(1);
          }
        }
        @media (prefers-reduced-motion: reduce) {
          .rv-eq span {
            animation: none;
          }
        }
      `}</style>
    </span>
  );
}

function MenuIcon({ size = 20 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.1" strokeLinecap="round">
      <path d="M4 6h16M4 12h16M4 18h16" />
    </svg>
  );
}

function HomeIcon({ size = 20, active }: { size?: number; active?: boolean }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill={active ? 'currentColor' : 'none'} stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <path d="M3 10.5L12 3l9 7.5V20a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z" />
    </svg>
  );
}

function SearchIcon({ size = 20 }: { size?: number; active?: boolean }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.1" strokeLinecap="round" strokeLinejoin="round">
      <circle cx="11" cy="11" r="7" />
      <path d="m20 20-3.8-3.8" />
    </svg>
  );
}

function LibraryIcon({ size = 20, active }: { size?: number; active?: boolean }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill={active ? 'currentColor' : 'none'} stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <path d="M4 19V5a2 2 0 0 1 2-2h2v18H6a2 2 0 0 1-2-2zM12 3h2v18h-2zM18 4l3 1v16l-3-1z" />
    </svg>
  );
}

function HistoryIcon({ size = 20 }: { size?: number; active?: boolean }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <path d="M3 12a9 9 0 1 0 3-6.7L3 8" />
      <path d="M3 3v5h5" />
      <path d="M12 7v5l3 2" />
    </svg>
  );
}

function JamIcon({ size = 20 }: { size?: number; active?: boolean }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <circle cx="9" cy="7" r="3" />
      <path d="M3 20c0-3.3 2.7-5 6-5s6 1.7 6 5" />
      <path d="M17 11a3 3 0 0 1 0-6M21 20c0-2.5-1.6-4.2-4-4.8" />
    </svg>
  );
}

function PlayIcon({ size = 20 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="currentColor">
      <path d="M8 5.5v13l11-6.5z" />
    </svg>
  );
}

function PauseIcon({ size = 20 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="currentColor">
      <rect x="6" y="5" width="4" height="14" rx="1.2" />
      <rect x="14" y="5" width="4" height="14" rx="1.2" />
    </svg>
  );
}

function PrevIcon({ size = 20 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="currentColor">
      <rect x="5" y="6" width="2.4" height="12" rx="1" />
      <path d="M18 6.2v11.6L9.2 12z" />
    </svg>
  );
}

function NextIcon({ size = 20 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="currentColor">
      <rect x="16.6" y="6" width="2.4" height="12" rx="1" />
      <path d="M6 6.2v11.6L14.8 12z" />
    </svg>
  );
}

function ShuffleIcon({ size = 20 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.1" strokeLinecap="round" strokeLinejoin="round">
      <path d="M16 3h5v5M4 20L21 3M21 16v5h-5M15 15l6 6M4 4l5 5" />
    </svg>
  );
}

function RepeatIcon({ size = 20, one }: { size?: number; one?: boolean }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.1" strokeLinecap="round" strokeLinejoin="round">
      <path d="M17 2l4 4-4 4" />
      <path d="M3 11v-1a4 4 0 0 1 4-4h14" />
      <path d="M7 22l-4-4 4-4" />
      <path d="M21 13v1a4 4 0 0 1-4 4H3" />
      {one && <text x="10.2" y="15" fontSize="8" fill="currentColor" stroke="none" fontWeight="700">1</text>}
    </svg>
  );
}

function VolumeIcon({ size = 20, muted }: { size?: number; muted?: boolean }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <path d="M11 5 6 9H2v6h4l5 4z" />
      {muted ? (
        <path d="m22 9-6 6M16 9l6 6" />
      ) : (
        <path d="M15.5 8.5a5 5 0 0 1 0 7M19 5a9.5 9.5 0 0 1 0 14" />
      )}
    </svg>
  );
}

function HeartIcon({ size = 20, filled }: { size?: number; filled?: boolean }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill={filled ? 'currentColor' : 'none'} stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <path d="M12 21s-7-4.5-9.2-9A5.4 5.4 0 0 1 12 6.1 5.4 5.4 0 0 1 21.2 12C19 16.5 12 21 12 21z" />
    </svg>
  );
}

function RadioIcon({ size = 20 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <circle cx="12" cy="12" r="2.2" fill="currentColor" />
      <path d="M16.2 7.8a6 6 0 0 1 0 8.4M7.8 16.2a6 6 0 0 1 0-8.4" />
      <path d="M19.1 4.9a10 10 0 0 1 0 14.2M4.9 19.1a10 10 0 0 1 0-14.2" />
    </svg>
  );
}

function QueueAddIcon({ size = 20 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <path d="M4 7h12M4 12h12M4 17h8M16 17h6M19 14v6" />
    </svg>
  );
}

function ChevronUpIcon({ size = 20 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round">
      <path d="m6 15 6-6 6 6" />
    </svg>
  );
}

function CloseIcon({ size = 18 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round">
      <path d="M18 6 6 18M6 6l12 12" />
    </svg>
  );
}
