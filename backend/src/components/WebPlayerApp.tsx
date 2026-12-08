'use client';

import { useCallback, useEffect, useMemo, useState } from 'react';
import type { CloudTrack } from '@/lib/types';
import { formatTime, useWebPlayer, type RepeatMode } from '@/lib/web/useWebPlayer';

type WebTab = 'home' | 'search' | 'library' | 'jam' | 'account';
type DrawerTab = 'queue' | 'lyrics';

const HOME_MOODS = ['All', 'Chill', 'Focus', 'Late Night', 'Workout', 'Indie', 'Jazz'] as const;

export function WebPlayerApp() {
  const player = useWebPlayer();
  const [tab, setTab] = useState<WebTab>('home');
  const [searchQuery, setSearchQuery] = useState('');
  const [searchResults, setSearchResults] = useState<CloudTrack[]>([]);
  const [searching, setSearching] = useState(false);

  const [nowPlayingOpen, setNowPlayingOpen] = useState(false);
  const [drawerTab, setDrawerTab] = useState<DrawerTab>('queue');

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

  const quickPicks = useMemo(() => player.homeTracks.slice(0, 8), [player.homeTracks]);
  const keepListening = useMemo(() => {
    if (player.recentTracks.length > 0) return player.recentTracks.slice(0, 10);
    return player.homeTracks.slice(8, 18);
  }, [player.homeTracks, player.recentTracks]);
  const discoverGrid = useMemo(() => player.homeTracks.slice(8), [player.homeTracks]);

  const handleGlobalShuffle = useCallback(() => {
    const pool =
      tab === 'search' && searchResults.length > 0
        ? searchResults
        : tab === 'library' && selectedPlaylist && selectedPlaylist.tracks.length > 0
          ? selectedPlaylist.tracks
          : tab === 'library' && player.likedTracks.length > 0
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
    void player.playTrack(copy[0]!, copy);
  }, [player, searchResults, selectedPlaylist, tab]);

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
    <div className="rv-shell">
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

      {/* Landscape / Desktop Left Navigation Rail */}
      <aside className="rv-sidebar">
        <div className="rv-brand">
          <img src="/icons/icon-192.png" alt="RiVibe" width={36} height={36} className="rv-logo" />
          <div className="rv-brand-copy">
            <div className="rv-brand-title">RiVibe</div>
            <div className="rv-brand-sub">Obsidian Stream</div>
          </div>
        </div>

        <nav className="rv-side-nav" aria-label="Main navigation">
          {(
            [
              ['home', 'Home', HomeIcon],
              ['search', 'Search', SearchIcon],
              ['library', 'Library', LibraryIcon],
              ['jam', 'Shared Jam', JamIcon],
            ] as const
          ).map(([id, label, Icon]) => (
            <button
              key={id}
              type="button"
              onClick={() => setTab(id)}
              className={`rv-nav-btn ${tab === id ? 'active' : ''}`}
              title={label}
            >
              <span className="rv-nav-ico">
                <Icon size={19} active={tab === id} />
              </span>
              <span className="rv-nav-label">{label}</span>
            </button>
          ))}

          <button
            type="button"
            onClick={() => setTab('account')}
            className={`rv-nav-btn ${tab === 'account' ? 'active' : ''}`}
            title={player.user ? player.user.displayName : 'Sign In'}
          >
            <span className="rv-avatar-badge" style={{ width: 24, height: 24, fontSize: 11 }}>
              {userInitial}
              {player.user && <span className="rv-online-dot" />}
            </span>
            <span className="rv-nav-label">
              {player.user ? player.user.displayName : 'Sign In'}
            </span>
          </button>
        </nav>

        <div className="rv-side-foot">
          <button
            type="button"
            onClick={handleGlobalShuffle}
            className="rv-shuffle-rail-btn"
            title="Shuffle Play"
          >
            <ShuffleIcon size={17} />
            <span className="rv-nav-label">Shuffle Play</span>
          </button>

          {player.installPrompt && (
            <button
              type="button"
              onClick={() => void player.triggerInstallPrompt()}
              className="rv-install-btn"
            >
              <span className="rv-nav-label">+ Install App</span>
            </button>
          )}

          <label className="rv-switch-label" title="Autoplay Similar">
            <input
              type="checkbox"
              checked={player.autoplay}
              onChange={(e) => player.setAutoplay(e.target.checked)}
            />
            <span className="rv-nav-label">Autoplay Similar</span>
          </label>
        </div>
      </aside>

      {/* Center Discovery & Content Pane */}
      <main className="rv-main">
        {/* Android Obsidian Sticky Top Bar */}
        <header className="rv-topbar">
          <div className="rv-topbar-left">
            <button
              type="button"
              onClick={() => setTab('account')}
              className="rv-avatar-badge rv-mobile-only"
              title="Account & Sync"
            >
              {userInitial}
              {player.user && <span className="rv-online-dot" />}
            </button>

            {tab === 'home' ? (
              <div className="rv-mood-strip" role="tablist" aria-label="Mood filters">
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
              <h1 className="rv-page-title">
                {tab === 'search' && 'Search'}
                {tab === 'library' && 'Your Library'}
                {tab === 'jam' && 'Shared Jam'}
                {tab === 'account' && (player.user ? `Hi, ${player.user.displayName}` : 'Cloud Sync')}
              </h1>
            )}
          </div>

          <div className="rv-topbar-actions">
            {tab !== 'search' && (
              <button
                type="button"
                onClick={() => setTab('search')}
                className="rv-quick-search-pill rv-desktop-only"
              >
                <SearchIcon size={15} />
                <span>Search songs, artists...</span>
              </button>
            )}
            {player.jamRoom && (
              <button
                type="button"
                onClick={() => setTab('jam')}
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
          </div>
        </header>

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

          {/* HOME TAB (mirrors Android HomeScreen in Landscape 2-column Quick Picks + Horizontal Shelf) */}
          {tab === 'home' && (
            <section className="rv-section">
              <div className="rv-section-head">
                <div>
                  <div className="rv-eyebrow">START LISTENING</div>
                  <h2 className="rv-section-title">Quick Picks</h2>
                </div>
                {quickPicks.length > 0 && (
                  <button
                    type="button"
                    className="rv-playall-pill"
                    onClick={() => void player.playTrack(quickPicks[0]!, player.homeTracks)}
                  >
                    Play all
                  </button>
                )}
              </div>

              {player.loadingHome && quickPicks.length === 0 ? (
                <div className="rv-muted" style={{ padding: '24px 0' }}>
                  Loading live catalog...
                </div>
              ) : (
                <>
                  <div className="rv-quick-picks-grid">
                    {quickPicks.map((item) => (
                      <TrackListRow
                        key={`qp-${item.id}`}
                        track={item}
                        compact
                        active={track?.id === item.id}
                        isPlaying={player.isPlaying && track?.id === item.id}
                        liked={likedIds.has(item.id)}
                        onPlay={() => void player.playTrack(item, player.homeTracks)}
                        onQueue={() => player.addToQueue(item)}
                        onToggleLike={() => void player.toggleLike(item)}
                        playlists={player.playlists}
                        onAddToPlaylist={(pid) => void player.addTrackToPlaylist(pid, item)}
                      />
                    ))}
                  </div>

                  {keepListening.length > 0 && (
                    <div style={{ marginTop: 26 }}>
                      <div className="rv-section-head" style={{ marginBottom: 12 }}>
                        <h2 className="rv-section-title">
                          {player.recentTracks.length > 0 ? 'Keep Listening' : 'Trending Shelf'}
                        </h2>
                      </div>
                      <div className="rv-hstrip">
                        {keepListening.map((item) => (
                          <SquareTrackCard
                            key={`keep-${item.id}`}
                            track={item}
                            stripWidth
                            active={track?.id === item.id}
                            isPlaying={player.isPlaying && track?.id === item.id}
                            onPlay={() => void player.playTrack(item, keepListening)}
                            onQueue={() => player.addToQueue(item)}
                          />
                        ))}
                      </div>
                    </div>
                  )}

                  {discoverGrid.length > 0 && (
                    <div style={{ marginTop: 26 }}>
                      <div className="rv-section-head" style={{ marginBottom: 12 }}>
                        <h2 className="rv-section-title">For You & Global Discover</h2>
                      </div>
                      <div className="rv-grid">
                        {discoverGrid.map((item) => (
                          <SquareTrackCard
                            key={`disc-${item.id}`}
                            track={item}
                            active={track?.id === item.id}
                            isPlaying={player.isPlaying && track?.id === item.id}
                            onPlay={() => void player.playTrack(item, player.homeTracks)}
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
              <div className="rv-search-wrap">
                <div className="rv-search-field">
                  <SearchIcon size={17} />
                  <input
                    type="search"
                    value={searchQuery}
                    onChange={(e) => setSearchQuery(e.target.value)}
                    placeholder="Songs, artists, albums..."
                    className="rv-search-input"
                    autoFocus
                  />
                </div>
                {searchQuery && (
                  <button type="button" onClick={() => setSearchQuery('')} className="rv-chip-btn">
                    Clear
                  </button>
                )}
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
                      void player.playTrack(
                        item,
                        searchResults.length > 0 ? searchResults : player.homeTracks,
                      )
                    }
                    onQueue={() => player.addToQueue(item)}
                    onToggleLike={() => void player.toggleLike(item)}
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
                      Sign in to load your cloud playlists, taste profile, and liked songs across devices.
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
                          void player.playTrack(selectedPlaylist.tracks[0]!, selectedPlaylist.tracks)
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
                        onPlay={() => void player.playTrack(item, selectedPlaylist.tracks)}
                        onQueue={() => player.addToQueue(item)}
                        onToggleLike={() => void player.toggleLike(item)}
                      />
                    ))}
                  </div>
                </div>
              ) : (
                <>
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

                  <div className="rv-library-hero-row">
                    <div
                      className="rv-liked-hero"
                      onClick={() => {
                        if (player.likedTracks.length > 0) {
                          void player.playTrack(player.likedTracks[0]!, player.likedTracks);
                        }
                      }}
                    >
                      <div className="rv-liked-heart-badge">
                        <HeartIcon size={24} filled />
                      </div>
                      <div>
                        <div style={{ fontSize: 16, fontWeight: 700 }}>Liked Songs</div>
                        <div className="rv-muted">
                          {player.likedTracks.length} {player.likedTracks.length === 1 ? 'track' : 'tracks'} · Tap to play
                        </div>
                      </div>
                    </div>
                  </div>

                  <h2 className="rv-section-title" style={{ marginTop: 18, marginBottom: 12 }}>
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

                  <h2 className="rv-section-title" style={{ marginTop: 24, marginBottom: 10 }}>
                    Liked Songs ({player.likedTracks.length})
                  </h2>
                  <div className="rv-list">
                    {player.likedTracks.map((item) => (
                      <TrackListRow
                        key={item.id}
                        track={item}
                        active={track?.id === item.id}
                        isPlaying={player.isPlaying && track?.id === item.id}
                        liked
                        onPlay={() => void player.playTrack(item, player.likedTracks)}
                        onQueue={() => player.addToQueue(item)}
                        onToggleLike={() => void player.toggleLike(item)}
                      />
                    ))}
                    {player.likedTracks.length === 0 && (
                      <div className="rv-empty">Tap the heart on any song to save it to Liked Songs.</div>
                    )}
                  </div>
                </>
              )}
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
            </section>
          )}
        </div>
      </main>

      {/* LANDSCAPE RIGHT NOW PLAYING + QUEUE/LYRICS PANEL (wide viewports >= 1040px) */}
      <aside className="rv-right-dock" aria-label="Now Playing dock">
        {track ? (
          <NowPlayingPanel
            track={track}
            liked={likedIds.has(track.id)}
            isPlaying={player.isPlaying}
            isLoadingStream={player.isLoadingStream}
            currentTime={player.currentTime}
            duration={player.duration}
            volume={player.volume}
            playbackRate={player.playbackRate}
            shuffle={player.shuffle}
            repeatMode={player.repeatMode}
            autoplay={player.autoplay}
            queue={player.queue}
            queueIndex={player.queueIndex}
            lyricsState={player.lyricsState}
            activeLyricIndex={activeLyricIndex}
            drawerTab={drawerTab}
            onChangeDrawerTab={setDrawerTab}
            onTogglePlay={() => void player.togglePlay()}
            onPrev={() => void player.prevTrack()}
            onNext={() => void player.nextTrack(true)}
            onSeek={(s) => player.seekTo(s)}
            onVolume={(v) => player.setVolume(v)}
            onRate={(r) => player.setPlaybackRate(r)}
            onToggleShuffle={() => player.setShuffle((s) => !s)}
            onCycleRepeat={() =>
              player.setRepeatMode((m) => (m === 'off' ? 'all' : m === 'all' ? 'one' : 'off'))
            }
            onToggleLike={() => void player.toggleLike(track)}
            onStartRadio={() => void player.startTrackRadio(track)}
            onSelectQueueIndex={(idx) => void player.playAtQueueIndex(idx)}
            onExpand={() => setNowPlayingOpen(true)}
            compact
          />
        ) : (
          <div className="rv-dock-empty">
            <div className="rv-dock-empty-art">
              <RadioIcon size={30} />
            </div>
            <div style={{ fontWeight: 700, fontSize: 15 }}>Ready to Stream</div>
            <div className="rv-muted" style={{ textAlign: 'center', maxWidth: 220 }}>
              Pick any track from Quick Picks or Search to start playing in Obsidian mode.
            </div>
          </div>
        )}
      </aside>

      {/* EXPANDED FULL-SCREEN ANDROID NOW PLAYING SHEET (Landscape split or Portrait stack) */}
      {nowPlayingOpen && track && (
        <div className="rv-np-overlay" role="dialog" aria-modal="true" aria-label="Now Playing">
          <div className="rv-np-header">
            <button
              type="button"
              className="rv-frosted-circle-btn"
              onClick={() => setNowPlayingOpen(false)}
              aria-label="Close now playing"
            >
              <ChevronDownIcon size={22} />
            </button>

            <div className="rv-album-pill">
              {track.album || 'Now Playing'}
            </div>

            <div className="rv-tab-pills">
              <button
                type="button"
                className={`rv-chip-btn ${drawerTab === 'queue' ? 'rv-accent-chip' : ''}`}
                onClick={() => setDrawerTab('queue')}
              >
                Queue ({player.queue.length})
              </button>
              <button
                type="button"
                className={`rv-chip-btn ${drawerTab === 'lyrics' ? 'rv-accent-chip' : ''}`}
                onClick={() => setDrawerTab('lyrics')}
              >
                Lyrics
              </button>
            </div>
          </div>

          <NowPlayingPanel
            track={track}
            liked={likedIds.has(track.id)}
            isPlaying={player.isPlaying}
            isLoadingStream={player.isLoadingStream}
            currentTime={player.currentTime}
            duration={player.duration}
            volume={player.volume}
            playbackRate={player.playbackRate}
            shuffle={player.shuffle}
            repeatMode={player.repeatMode}
            autoplay={player.autoplay}
            queue={player.queue}
            queueIndex={player.queueIndex}
            lyricsState={player.lyricsState}
            activeLyricIndex={activeLyricIndex}
            drawerTab={drawerTab}
            onChangeDrawerTab={setDrawerTab}
            onTogglePlay={() => void player.togglePlay()}
            onPrev={() => void player.prevTrack()}
            onNext={() => void player.nextTrack(true)}
            onSeek={(s) => player.seekTo(s)}
            onVolume={(v) => player.setVolume(v)}
            onRate={(r) => player.setPlaybackRate(r)}
            onToggleShuffle={() => player.setShuffle((s) => !s)}
            onCycleRepeat={() =>
              player.setRepeatMode((m) => (m === 'off' ? 'all' : m === 'all' ? 'one' : 'off'))
            }
            onToggleLike={() => void player.toggleLike(track)}
            onStartRadio={() => void player.startTrackRadio(track)}
            onSelectQueueIndex={(idx) => void player.playAtQueueIndex(idx)}
            compact={false}
          />
        </div>
      )}

      {/* FLOATING ANDROID MINI PLAYER BAR (hidden when wide right dock is shown) */}
      {track && (
        <div className="rv-playerbar-wrap">
          <div className="rv-playerbar">
            <div className="rv-bar-progress-track">
              <div className="rv-bar-progress" style={{ width: `${pct}%` }} />
            </div>
            <div className="rv-bar-body">
              <div className="rv-bar-left" onClick={() => setNowPlayingOpen(true)}>
                <img
                  src={track.artworkUrl || '/icons/icon-192.png'}
                  alt=""
                  width={44}
                  height={44}
                  className="rv-row-art"
                />
                <div className="rv-row-meta">
                  <div className="rv-row-title">{track.title}</div>
                  <div className="rv-row-sub">{track.artist}</div>
                </div>
              </div>

              <div className="rv-bar-controls">
                <button
                  type="button"
                  className={`rv-bar-ico-btn ${likedIds.has(track.id) ? 'active' : ''}`}
                  onClick={() => void player.toggleLike(track)}
                  aria-label={likedIds.has(track.id) ? 'Unlike current track' : 'Like current track'}
                >
                  <HeartIcon size={19} filled={likedIds.has(track.id)} />
                </button>
                <button
                  type="button"
                  className="rv-bar-ico-btn"
                  onClick={() => void player.prevTrack()}
                  aria-label="Previous track"
                >
                  <PrevIcon size={21} />
                </button>
                <button
                  type="button"
                  className="rv-bar-play"
                  onClick={() => void player.togglePlay()}
                  aria-label={player.isPlaying ? 'Pause' : 'Play'}
                >
                  {player.isLoadingStream ? (
                    <span className="rv-spin-dot" />
                  ) : player.isPlaying ? (
                    <PauseIcon size={18} />
                  ) : (
                    <span style={{ display: 'inline-flex', transform: 'translateX(1px)' }}>
                      <PlayIcon size={18} />
                    </span>
                  )}
                </button>
                <button
                  type="button"
                  className="rv-bar-ico-btn"
                  onClick={() => void player.nextTrack(true)}
                  aria-label="Next track"
                >
                  <NextIcon size={21} />
                </button>
              </div>
            </div>
          </div>
        </div>
      )}

      {/* Floating Purple Android Shuffle FAB on compact/tablet viewports */}
      {!nowPlayingOpen && (
        <button
          type="button"
          className={`rv-mobile-shuffle-fab ${track ? 'with-bar' : ''}`}
          onClick={handleGlobalShuffle}
          aria-label="Shuffle play"
          title="Shuffle play"
        >
          <ShuffleIcon size={21} />
        </button>
      )}

      {/* Portrait Mobile Obsidian Bottom Navigation */}
      <nav className="rv-bottom-nav" aria-label="Mobile navigation">
        {(
          [
            ['home', 'Home', HomeIcon],
            ['search', 'Search', SearchIcon],
            ['library', 'Library', LibraryIcon],
            ['jam', 'Jam', JamIcon],
          ] as const
        ).map(([id, label, Icon]) => (
          <button
            key={id}
            type="button"
            onClick={() => setTab(id)}
            className={`rv-bnav-btn ${tab === id ? 'active' : ''}`}
          >
            <Icon size={19} active={tab === id} />
            <span>{label}</span>
          </button>
        ))}
      </nav>

      <style jsx>{`
        .rv-shell {
          height: 100dvh;
          display: flex;
          background:
            radial-gradient(ellipse 65% 42% at 38% -6%, rgba(124, 92, 255, 0.16), transparent 72%),
            #090b10;
          color: #f4f5f7;
          overflow: hidden;
        }

        /* Sidebar Navigation Rail */
        .rv-sidebar {
          width: 224px;
          flex-shrink: 0;
          padding: 18px 12px 16px;
          border-right: 1px solid rgba(255, 255, 255, 0.08);
          display: flex;
          flex-direction: column;
          gap: 16px;
          background: #0b0e15;
          overflow-y: auto;
        }
        .rv-brand {
          display: flex;
          align-items: center;
          gap: 10px;
          padding: 4px 8px;
        }
        .rv-logo {
          border-radius: 10px;
          object-fit: cover;
          outline: 1px solid rgba(255, 255, 255, 0.1);
          outline-offset: -1px;
        }
        .rv-brand-title {
          font-size: 18px;
          font-weight: 800;
          letter-spacing: -0.02em;
          color: #f4f5f7;
        }
        .rv-brand-sub {
          font-size: 11px;
          color: #a78bfa;
          font-weight: 600;
        }
        .rv-side-nav {
          display: grid;
          gap: 5px;
        }
        .rv-nav-btn {
          display: flex;
          align-items: center;
          gap: 11px;
          text-align: left;
          background: transparent;
          border: 1px solid transparent;
          color: rgba(244, 245, 247, 0.68);
          padding: 10px 12px;
          border-radius: 12px;
          font-size: 13.5px;
          font-weight: 600;
          cursor: pointer;
          transition-property: background-color, border-color, color, transform;
          transition-duration: 150ms;
          transition-timing-function: ease-out;
        }
        .rv-nav-btn:hover {
          background: rgba(255, 255, 255, 0.05);
          color: #f4f5f7;
        }
        .rv-nav-btn:active {
          transform: scale(0.98);
        }
        .rv-nav-btn.active {
          background: rgba(124, 92, 255, 0.16);
          border-color: rgba(167, 139, 250, 0.34);
          color: #f4f5f7;
        }
        .rv-nav-ico {
          display: inline-flex;
          align-items: center;
          justify-content: center;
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
          flex-shrink: 0;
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
        .rv-side-foot {
          margin-top: auto;
          display: grid;
          gap: 10px;
          padding-top: 10px;
          border-top: 1px solid rgba(255, 255, 255, 0.07);
        }
        .rv-shuffle-rail-btn {
          display: flex;
          align-items: center;
          justify-content: center;
          gap: 8px;
          background: #7c3aed;
          border: 1px solid #8b5cf6;
          color: #fff;
          padding: 10px 12px;
          border-radius: 999px;
          font-size: 13px;
          font-weight: 700;
          cursor: pointer;
          transition-property: transform, background-color;
          transition-duration: 150ms;
        }
        .rv-shuffle-rail-btn:active {
          transform: scale(0.96);
        }
        .rv-install-btn {
          background: rgba(124, 92, 255, 0.16);
          border: 1px solid rgba(167, 139, 250, 0.35);
          color: #e9ddff;
          padding: 9px 12px;
          border-radius: 10px;
          font-size: 12.5px;
          font-weight: 700;
          cursor: pointer;
        }
        .rv-switch-label {
          display: flex;
          align-items: center;
          gap: 8px;
          font-size: 12.5px;
          color: rgba(244, 245, 247, 0.76);
          padding: 4px 6px;
          cursor: pointer;
        }

        /* Center Content Feed */
        .rv-main {
          flex: 1;
          min-width: 0;
          height: 100%;
          overflow-y: auto;
          display: flex;
          flex-direction: column;
        }
        .rv-topbar {
          position: sticky;
          top: 0;
          z-index: 20;
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 12px;
          padding: calc(env(safe-area-inset-top, 0px) + 10px) 20px 10px;
          background: rgba(9, 11, 16, 0.92);
          backdrop-filter: blur(18px);
          border-bottom: 1px solid rgba(255, 255, 255, 0.08);
        }
        .rv-topbar-left {
          display: flex;
          align-items: center;
          gap: 12px;
          min-width: 0;
          flex: 1;
        }
        .rv-mood-strip {
          display: flex;
          align-items: center;
          gap: 8px;
          overflow-x: auto;
          scrollbar-width: none;
          padding: 2px 0;
        }
        .rv-mood-strip::-webkit-scrollbar {
          display: none;
        }
        .rv-mood-pill {
          flex-shrink: 0;
          height: 32px;
          padding: 0 15px;
          border-radius: 999px;
          border: 1px solid rgba(255, 255, 255, 0.08);
          background: #121620;
          color: rgba(244, 245, 247, 0.72);
          font-size: 12px;
          font-weight: 600;
          cursor: pointer;
          transition-property: background-color, border-color, color, transform;
          transition-duration: 150ms;
        }
        .rv-mood-pill.active {
          background: #7c5cff;
          border-color: #8d70ff;
          color: #fff;
        }
        .rv-mood-pill:active {
          transform: scale(0.96);
        }
        .rv-page-title {
          margin: 0;
          font-size: 21px;
          font-weight: 700;
          letter-spacing: -0.02em;
        }
        .rv-topbar-actions {
          display: flex;
          align-items: center;
          gap: 8px;
          flex-shrink: 0;
        }
        .rv-quick-search-pill {
          display: inline-flex;
          align-items: center;
          gap: 8px;
          padding: 7px 14px;
          border-radius: 999px;
          background: #121620;
          border: 1px solid rgba(255, 255, 255, 0.1);
          color: rgba(244, 245, 247, 0.56);
          font-size: 12.5px;
          cursor: pointer;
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
        .rv-content-inner {
          padding: 16px 20px 44px;
          max-width: 1180px;
          width: 100%;
          box-sizing: border-box;
        }
        .rv-section-head {
          display: flex;
          align-items: flex-end;
          justify-content: space-between;
          gap: 12px;
          margin-bottom: 12px;
        }
        .rv-eyebrow {
          font-size: 10px;
          font-weight: 700;
          letter-spacing: 0.14em;
          color: #a78bfa;
          margin-bottom: 2px;
        }
        .rv-section-title {
          font-size: 19px;
          font-weight: 700;
          margin: 0;
          text-wrap: balance;
        }
        .rv-playall-pill {
          background: #121620;
          border: 1px solid rgba(255, 255, 255, 0.12);
          color: #f4f5f7;
          border-radius: 999px;
          padding: 7px 15px;
          font-size: 12px;
          font-weight: 600;
          cursor: pointer;
          transition-property: background-color, transform;
          transition-duration: 150ms;
        }
        .rv-playall-pill:active {
          transform: scale(0.96);
        }

        /* Android Quick Picks 2-column grid in landscape */
        .rv-quick-picks-grid {
          display: grid;
          grid-template-columns: repeat(2, minmax(0, 1fr));
          gap: 4px 14px;
        }

        /* Keep Listening Horizontal Strip */
        .rv-hstrip {
          display: flex;
          gap: 11px;
          overflow-x: auto;
          padding-bottom: 6px;
          scrollbar-width: thin;
        }
        .rv-grid {
          display: grid;
          grid-template-columns: repeat(auto-fill, minmax(154px, 1fr));
          gap: 12px;
        }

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

        .rv-search-wrap {
          display: flex;
          gap: 8px;
          margin-bottom: 14px;
        }
        .rv-search-field {
          flex: 1;
          min-width: 0;
          display: flex;
          align-items: center;
          gap: 10px;
          padding: 0 14px;
          border-radius: 14px;
          border: 1px solid rgba(255, 255, 255, 0.12);
          background: #121620;
          color: rgba(244, 245, 247, 0.65);
        }
        .rv-search-input {
          flex: 1;
          min-width: 0;
          border: none;
          background: transparent;
          color: #f4f5f7;
          padding: 11px 0;
          font-size: 14px;
          outline: none;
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
          padding: 8px 13px;
          border-radius: 10px;
          font-size: 12.5px;
          font-weight: 600;
          cursor: pointer;
        }
        .rv-accent-chip,
        .rv-accent-btn {
          background: #7c5cff;
          border: 1px solid #8d70ff;
          color: #fff;
          padding: 9px 15px;
          border-radius: 10px;
          font-size: 13px;
          font-weight: 700;
          cursor: pointer;
        }
        .rv-list {
          display: grid;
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
        .rv-library-hero-row {
          display: grid;
          gap: 12px;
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
          background: linear-gradient(135deg, #7c5cff, #ec4899);
          display: flex;
          align-items: center;
          justify-content: center;
          color: #fff;
          flex-shrink: 0;
        }
        .rv-pl-grid {
          display: grid;
          grid-template-columns: repeat(auto-fill, minmax(150px, 1fr));
          gap: 10px;
        }
        .rv-pl-card {
          text-align: left;
          background: #10131b;
          border: 1px solid rgba(255, 255, 255, 0.08);
          border-radius: 14px;
          padding: 8px;
          color: #f4f5f7;
          cursor: pointer;
          display: grid;
          gap: 6px;
        }
        .rv-pl-art-wrap {
          width: 100%;
          aspect-ratio: 1;
          border-radius: 10px;
          overflow: hidden;
          background: #161b26;
        }
        .rv-pl-art {
          width: 100%;
          height: 100%;
          object-fit: cover;
          display: block;
        }
        .rv-pl-art-placeholder {
          width: 100%;
          height: 100%;
          display: flex;
          align-items: center;
          justify-content: center;
          color: #a78bfa;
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
          color: #a78bfa;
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

        /* Landscape Right Docked Now Playing Panel */
        .rv-right-dock {
          width: 356px;
          flex-shrink: 0;
          height: 100%;
          border-left: 1px solid rgba(255, 255, 255, 0.08);
          background:
            radial-gradient(circle at 50% 8%, rgba(124, 92, 255, 0.2), transparent 56%),
            #0b0e15;
          padding: 16px;
          box-sizing: border-box;
          display: flex;
          flex-direction: column;
          overflow-y: auto;
        }
        .rv-dock-empty {
          margin: auto;
          display: grid;
          justify-items: center;
          gap: 10px;
        }
        .rv-dock-empty-art {
          width: 68px;
          height: 68px;
          border-radius: 18px;
          background: #161b26;
          border: 1px solid rgba(255, 255, 255, 0.1);
          display: flex;
          align-items: center;
          justify-content: center;
          color: #a78bfa;
        }

        /* Expanded Now Playing Modal */
        .rv-np-overlay {
          position: fixed;
          inset: 0;
          z-index: 60;
          background:
            radial-gradient(circle at 30% 15%, rgba(124, 92, 255, 0.24), transparent 55%),
            linear-gradient(180deg, #101421 0%, #090b10 100%);
          display: flex;
          flex-direction: column;
          padding: calc(env(safe-area-inset-top, 0px) + 12px) 22px calc(env(safe-area-inset-bottom, 0px) + 16px);
          overflow-y: auto;
        }
        .rv-np-header {
          display: flex;
          justify-content: space-between;
          align-items: center;
          gap: 12px;
          max-width: 1040px;
          width: 100%;
          margin: 0 auto 14px;
        }
        .rv-frosted-circle-btn {
          width: 38px;
          height: 38px;
          border-radius: 999px;
          border: 1px solid rgba(255, 255, 255, 0.14);
          background: rgba(22, 27, 38, 0.85);
          color: #f4f5f7;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
        }
        .rv-album-pill {
          max-width: 280px;
          padding: 6px 14px;
          border-radius: 999px;
          background: rgba(14, 18, 27, 0.85);
          border: 1px solid rgba(255, 255, 255, 0.14);
          font-size: 11.5px;
          font-weight: 600;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .rv-tab-pills {
          display: flex;
          gap: 8px;
        }

        /* Floating Android Mini PlayerBar & Shuffle FAB (hidden when right dock is active at >= 1040px) */
        .rv-playerbar-wrap,
        .rv-mobile-shuffle-fab {
          display: none;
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
          border-radius: 9px;
          object-fit: cover;
          flex-shrink: 0;
          outline: 1px solid rgba(255, 255, 255, 0.08);
          outline-offset: -1px;
        }
        .rv-row-meta {
          min-width: 0;
        }
        .rv-row-title {
          font-size: 13.5px;
          font-weight: 600;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .rv-row-sub {
          font-size: 11.5px;
          color: rgba(244, 245, 247, 0.65);
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .rv-bottom-nav {
          display: none;
        }
        .rv-mobile-only {
          display: none;
        }

        /* Tablet / Small Landscape (< 1040px): show floating PlayerBar & hide right dock */
        @media (max-width: 1039px) {
          .rv-right-dock {
            display: none;
          }
          .rv-sidebar {
            width: 72px;
            padding: 14px 8px;
            align-items: center;
          }
          .rv-brand-copy,
          .rv-nav-label {
            display: none;
          }
          .rv-nav-btn,
          .rv-shuffle-rail-btn {
            justify-content: center;
            padding: 10px;
            width: 44px;
            height: 44px;
          }
          .rv-content-inner {
            padding-bottom: 106px;
          }
          .rv-playerbar-wrap {
            display: block;
            position: fixed;
            left: 80px;
            right: 10px;
            bottom: calc(8px + env(safe-area-inset-bottom, 0px));
            z-index: 40;
          }
          .rv-playerbar {
            display: block;
            position: relative;
            background: rgba(13, 16, 24, 0.95);
            backdrop-filter: blur(18px);
            border: 1px solid rgba(255, 255, 255, 0.11);
            border-radius: 18px;
            overflow: hidden;
            box-shadow: 0 12px 32px rgba(0, 0, 0, 0.55);
          }
          .rv-bar-progress-track {
            height: 2.5px;
            width: 100%;
            background: rgba(255, 255, 255, 0.1);
          }
          .rv-bar-progress {
            height: 100%;
            background: #7c5cff;
            transition-property: width;
            transition-duration: 250ms;
            transition-timing-function: linear;
          }
          .rv-bar-body {
            display: flex;
            align-items: center;
            justify-content: space-between;
            gap: 10px;
            padding: 8px 10px;
          }
          .rv-bar-left {
            display: flex;
            align-items: center;
            gap: 10px;
            min-width: 0;
            flex: 1;
            cursor: pointer;
          }
          .rv-bar-controls {
            display: flex;
            align-items: center;
            gap: 4px;
            flex-shrink: 0;
          }
          .rv-bar-ico-btn {
            width: 38px;
            height: 38px;
            border-radius: 999px;
            border: none;
            background: transparent;
            color: #f4f5f7;
            display: inline-flex;
            align-items: center;
            justify-content: center;
            cursor: pointer;
          }
          .rv-bar-ico-btn.active {
            color: #a78bfa;
          }
          .rv-bar-play {
            width: 36px;
            height: 36px;
            border-radius: 999px;
            border: none;
            background: #f4f5f7;
            color: #090b10;
            display: inline-flex;
            align-items: center;
            justify-content: center;
            cursor: pointer;
          }
          .rv-mobile-shuffle-fab {
            display: inline-flex;
            align-items: center;
            justify-content: center;
            position: fixed;
            right: 18px;
            bottom: calc(18px + env(safe-area-inset-bottom, 0px));
            width: 50px;
            height: 50px;
            border-radius: 16px;
            border: 1px solid #8b5cf6;
            background: #7c3aed;
            color: #fff;
            z-index: 42;
            box-shadow: 0 10px 24px rgba(124, 58, 237, 0.42);
            cursor: pointer;
          }
          .rv-mobile-shuffle-fab.with-bar {
            bottom: calc(82px + env(safe-area-inset-bottom, 0px));
          }
        }

        /* Portrait Mobile (< 720px) */
        @media (max-width: 719px) {
          .rv-sidebar,
          .rv-desktop-only {
            display: none;
          }
          .rv-mobile-only {
            display: inline-flex;
          }
          .rv-topbar {
            padding: calc(env(safe-area-inset-top, 0px) + 8px) 14px 8px;
          }
          .rv-content-inner {
            padding: 12px 14px calc(env(safe-area-inset-bottom, 0px) + 150px);
          }
          .rv-quick-picks-grid {
            grid-template-columns: 1fr;
          }
          .rv-playerbar-wrap {
            left: 8px;
            right: 8px;
            bottom: calc(62px + env(safe-area-inset-bottom, 0px));
          }
          .rv-mobile-shuffle-fab {
            bottom: calc(74px + env(safe-area-inset-bottom, 0px));
          }
          .rv-mobile-shuffle-fab.with-bar {
            bottom: calc(136px + env(safe-area-inset-bottom, 0px));
          }
          .rv-bottom-nav {
            position: fixed;
            left: 0;
            right: 0;
            bottom: 0;
            z-index: 45;
            height: calc(58px + env(safe-area-inset-bottom, 0px));
            padding-bottom: env(safe-area-inset-bottom, 0px);
            background: #090b10;
            border-top: 1px solid rgba(255, 255, 255, 0.08);
            display: grid;
            grid-template-columns: repeat(4, 1fr);
          }
          .rv-bnav-btn {
            background: transparent;
            border: none;
            color: rgba(244, 245, 247, 0.56);
            font-size: 11px;
            font-weight: 600;
            display: flex;
            flex-direction: column;
            align-items: center;
            justify-content: center;
            gap: 3px;
            cursor: pointer;
          }
          .rv-bnav-btn.active {
            color: #a78bfa;
          }
        }

        /* Landscape Mobile Short Screens (compact header/overlay layout + 2-col Quick Picks) */
        @media (orientation: landscape) and (max-height: 540px) {
          .rv-topbar {
            padding: 7px 16px;
          }
          .rv-content-inner {
            padding: 12px 16px 88px;
          }
          .rv-quick-picks-grid {
            grid-template-columns: repeat(2, minmax(0, 1fr));
          }
        }
      `}</style>
    </div>
  );
}

interface NowPlayingPanelProps {
  track: CloudTrack;
  liked: boolean;
  isPlaying: boolean;
  isLoadingStream: boolean;
  currentTime: number;
  duration: number;
  volume: number;
  playbackRate: number;
  shuffle: boolean;
  repeatMode: RepeatMode;
  autoplay: boolean;
  queue: CloudTrack[];
  queueIndex: number;
  lyricsState: { lyrics: string | null; syncedLines: Array<{ timeSec: number; text: string }>; loading: boolean };
  activeLyricIndex: number;
  drawerTab: DrawerTab;
  onChangeDrawerTab: (t: DrawerTab) => void;
  onTogglePlay: () => void;
  onPrev: () => void;
  onNext: () => void;
  onSeek: (sec: number) => void;
  onVolume: (v: number) => void;
  onRate: (r: number) => void;
  onToggleShuffle: () => void;
  onCycleRepeat: () => void;
  onToggleLike: () => void;
  onStartRadio: () => void;
  onSelectQueueIndex: (idx: number) => void;
  onExpand?: () => void;
  compact: boolean;
}

function NowPlayingPanel({
  track,
  liked,
  isPlaying,
  isLoadingStream,
  currentTime,
  duration,
  volume,
  playbackRate,
  shuffle,
  repeatMode,
  autoplay,
  queue,
  queueIndex,
  lyricsState,
  activeLyricIndex,
  drawerTab,
  onChangeDrawerTab,
  onTogglePlay,
  onPrev,
  onNext,
  onSeek,
  onVolume,
  onRate,
  onToggleShuffle,
  onCycleRepeat,
  onToggleLike,
  onStartRadio,
  onSelectQueueIndex,
  onExpand,
  compact,
}: NowPlayingPanelProps) {
  return (
    <div className={compact ? 'rv-np-dock-inner' : 'rv-np-split'}>
      <div className="rv-np-player-col">
        {compact && (
          <div className="rv-dock-top-row">
            <span className="rv-eyebrow" style={{ marginBottom: 0 }}>
              NOW PLAYING
            </span>
            {onExpand && (
              <button
                type="button"
                onClick={onExpand}
                className="rv-squircle-sm"
                title="Expand Now Playing"
                aria-label="Expand Now Playing"
              >
                <ExpandIcon size={15} />
              </button>
            )}
          </div>
        )}

        <div className="rv-np-art-frame">
          <img
            src={track.artworkUrl || '/icons/icon-512.png'}
            alt={track.title}
            className="rv-np-cover"
          />
        </div>

        <div className="rv-np-meta-row">
          <div style={{ minWidth: 0, flex: 1 }}>
            <div className="rv-eyebrow" style={{ color: 'rgba(244,245,247,0.62)' }}>
              PLAYING FROM · {(track.album || 'Single').toUpperCase()}
            </div>
            <div className="rv-np-title">{track.title}</div>
            <div className="rv-np-artist">{track.artist}</div>
          </div>

          {/* Android stacked Radio above Like squircle buttons */}
          <div className="rv-stacked-actions">
            <button
              type="button"
              onClick={onStartRadio}
              className="rv-squircle-btn"
              title="Build radio queue from track"
              aria-label="Build radio queue from track"
              style={{ color: '#a78bfa' }}
            >
              <RadioIcon size={18} />
            </button>
            <button
              type="button"
              onClick={onToggleLike}
              className={`rv-squircle-btn ${liked ? 'liked' : ''}`}
              title={liked ? 'Unlike track' : 'Like track'}
              aria-label={liked ? 'Unlike track' : 'Like track'}
            >
              <HeartIcon size={18} filled={liked} />
            </button>
          </div>
        </div>

        <div className="rv-seek-box">
          <input
            type="range"
            min={0}
            max={Math.max(1, duration)}
            value={Math.min(duration || 1, currentTime)}
            onChange={(e) => onSeek(Number(e.target.value))}
            aria-label="Seek timeline"
            className="rv-range"
          />
          <div className="rv-seek-times">
            <span>{formatTime(currentTime)}</span>
            <span>{formatTime(duration)}</span>
          </div>
        </div>

        <div className="rv-np-controls">
          <button
            type="button"
            className={`rv-transport-btn ${shuffle ? 'active' : ''}`}
            onClick={onToggleShuffle}
            title="Shuffle"
            aria-label="Toggle shuffle"
          >
            <ShuffleIcon size={18} />
          </button>
          <button
            type="button"
            className="rv-transport-btn"
            onClick={onPrev}
            title="Previous"
            aria-label="Previous"
          >
            <PrevIcon size={24} />
          </button>
          <button
            type="button"
            className={`rv-play-fab ${compact ? 'compact' : ''}`}
            onClick={onTogglePlay}
            aria-label={isPlaying ? 'Pause' : 'Play'}
          >
            {isLoadingStream ? (
              <span className="rv-spin-dot" />
            ) : isPlaying ? (
              <PauseIcon size={compact ? 22 : 26} />
            ) : (
              <span style={{ display: 'inline-flex', transform: 'translateX(1px)' }}>
                <PlayIcon size={compact ? 22 : 26} />
              </span>
            )}
          </button>
          <button
            type="button"
            className="rv-transport-btn"
            onClick={onNext}
            title="Next"
            aria-label="Next"
          >
            <NextIcon size={24} />
          </button>
          <button
            type="button"
            className={`rv-transport-btn ${repeatMode !== 'off' ? 'active' : ''}`}
            onClick={onCycleRepeat}
            title={`Repeat: ${repeatMode}`}
            aria-label={`Repeat mode: ${repeatMode}`}
          >
            <RepeatIcon size={18} one={repeatMode === 'one'} />
          </button>
        </div>

        <div className="rv-speed-vol-row">
          <div className="rv-speed-pills">
            {[0.85, 1.0, 1.25].map((rate) => (
              <button
                key={rate}
                type="button"
                className={`rv-mini-pill ${playbackRate === rate ? 'active' : ''}`}
                onClick={() => onRate(rate)}
              >
                {rate}x
              </button>
            ))}
          </div>
          <input
            type="range"
            min={0}
            max={1}
            step={0.02}
            value={volume}
            onChange={(e) => onVolume(Number(e.target.value))}
            aria-label="Volume"
            className="rv-vol-range"
          />
        </div>
      </div>

      <div className="rv-np-drawer-col">
        {compact && (
          <div className="rv-dock-tabs">
            <button
              type="button"
              className={`rv-dock-tab ${drawerTab === 'queue' ? 'active' : ''}`}
              onClick={() => onChangeDrawerTab('queue')}
            >
              Up Next ({queue.length})
            </button>
            <button
              type="button"
              className={`rv-dock-tab ${drawerTab === 'lyrics' ? 'active' : ''}`}
              onClick={() => onChangeDrawerTab('lyrics')}
            >
              Lyrics
            </button>
          </div>
        )}

        {drawerTab === 'queue' ? (
          <div className="rv-queue-panel">
            <div className="rv-eyebrow" style={{ marginBottom: 8 }}>
              {autoplay ? 'AUTOPLAYING SIMILAR' : 'UP NEXT IN QUEUE'}
            </div>
            <div className="rv-q-list">
              {queue.map((item, idx) => (
                <button
                  key={`${item.id}-${idx}`}
                  type="button"
                  onClick={() => onSelectQueueIndex(idx)}
                  className={`rv-q-row ${idx === queueIndex ? 'current' : ''}`}
                >
                  <img
                    src={item.artworkUrl || '/icons/icon-192.png'}
                    alt=""
                    width={38}
                    height={38}
                    className="rv-q-art"
                  />
                  <div style={{ minWidth: 0, flex: 1 }}>
                    <div className="rv-q-title">{item.title}</div>
                    <div className="rv-q-sub">{item.artist}</div>
                  </div>
                  {idx === queueIndex && isPlaying && <EqualizerBars />}
                </button>
              ))}
            </div>
          </div>
        ) : (
          <div className="rv-lyrics-panel">
            {lyricsState.loading ? (
              <div className="rv-muted">Loading synced lyrics...</div>
            ) : lyricsState.syncedLines.length > 0 ? (
              lyricsState.syncedLines.map((line, i) => (
                <button
                  key={`${line.timeSec}-${i}`}
                  type="button"
                  onClick={() => onSeek(line.timeSec)}
                  className={`rv-lyric-line ${i === activeLyricIndex ? 'active' : ''}`}
                >
                  {line.text}
                </button>
              ))
            ) : (
              <pre className="rv-plain-lyrics">
                {lyricsState.lyrics ?? 'Lyrics are unavailable for this track.'}
              </pre>
            )}
          </div>
        )}
      </div>

      <style jsx>{`
        .rv-np-dock-inner {
          display: flex;
          flex-direction: column;
          gap: 12px;
          height: 100%;
          min-height: 0;
        }
        .rv-np-split {
          display: grid;
          grid-template-columns: minmax(280px, 1fr) minmax(280px, 1fr);
          gap: 24px;
          max-width: 1040px;
          width: 100%;
          margin: 0 auto;
          flex: 1;
          min-height: 0;
          align-items: stretch;
        }
        .rv-np-player-col {
          display: flex;
          flex-direction: column;
          gap: 12px;
        }
        .rv-dock-top-row {
          display: flex;
          align-items: center;
          justify-content: space-between;
        }
        .rv-squircle-sm {
          width: 30px;
          height: 30px;
          border-radius: 9px;
          background: #161b26;
          border: 1px solid rgba(255, 255, 255, 0.12);
          color: #f4f5f7;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
        }
        .rv-np-art-frame {
          width: ${compact ? '100%' : 'min(340px, 76vw, 44dvh)'};
          max-width: ${compact ? '250px' : '340px'};
          aspect-ratio: 1;
          margin: 0 auto;
          border-radius: 18px;
          overflow: hidden;
          box-shadow: 0 18px 46px rgba(0, 0, 0, 0.56);
          outline: 1px solid rgba(255, 255, 255, 0.1);
          outline-offset: -1px;
        }
        .rv-np-cover {
          width: 100%;
          height: 100%;
          object-fit: cover;
          display: block;
        }
        .rv-np-meta-row {
          display: flex;
          align-items: flex-end;
          justify-content: space-between;
          gap: 12px;
        }
        .rv-eyebrow {
          font-size: 10px;
          font-weight: 700;
          letter-spacing: 0.12em;
          color: #a78bfa;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .rv-np-title {
          font-size: ${compact ? '17px' : '21px'};
          font-weight: 700;
          line-height: 1.2;
          margin-top: 2px;
          display: -webkit-box;
          -webkit-line-clamp: 2;
          -webkit-box-orient: vertical;
          overflow: hidden;
        }
        .rv-np-artist {
          font-size: 13px;
          color: rgba(244, 245, 247, 0.72);
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
          margin-top: 2px;
        }
        .rv-stacked-actions {
          display: flex;
          flex-direction: column;
          gap: 6px;
          flex-shrink: 0;
        }
        .rv-squircle-btn {
          width: 36px;
          height: 36px;
          border-radius: 11px;
          background: rgba(22, 27, 38, 0.9);
          border: 1px solid rgba(255, 255, 255, 0.13);
          color: #f4f5f7;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
          transition-property: background-color, border-color, color, transform;
          transition-duration: 150ms;
        }
        .rv-squircle-btn.liked {
          background: rgba(124, 92, 255, 0.22);
          border-color: rgba(167, 139, 250, 0.45);
          color: #a78bfa;
        }
        .rv-squircle-btn:active {
          transform: scale(0.95);
        }
        .rv-seek-box {
          display: grid;
          gap: 4px;
        }
        .rv-range {
          width: 100%;
          accent-color: #a78bfa;
          cursor: pointer;
        }
        .rv-seek-times {
          display: flex;
          justify-content: space-between;
          font-size: 11.5px;
          color: rgba(244, 245, 247, 0.62);
          font-variant-numeric: tabular-nums;
        }
        .rv-np-controls {
          display: flex;
          align-items: center;
          justify-content: space-between;
          max-width: 320px;
          width: 100%;
          margin: 0 auto;
        }
        .rv-transport-btn {
          width: 40px;
          height: 40px;
          border-radius: 12px;
          border: 1px solid transparent;
          background: rgba(255, 255, 255, 0.06);
          color: #f4f5f7;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
        }
        .rv-transport-btn.active {
          background: rgba(124, 92, 255, 0.2);
          border-color: rgba(167, 139, 250, 0.42);
          color: #a78bfa;
        }
        .rv-play-fab {
          width: 58px;
          height: 58px;
          border-radius: 999px;
          border: none;
          background: #f4f5f7;
          color: #090b10;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          box-shadow: 0 10px 24px rgba(0, 0, 0, 0.45);
          cursor: pointer;
          transition-property: transform;
          transition-duration: 150ms;
        }
        .rv-play-fab.compact {
          width: 48px;
          height: 48px;
        }
        .rv-play-fab:active {
          transform: scale(0.95);
        }
        .rv-speed-vol-row {
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 10px;
        }
        .rv-speed-pills {
          display: flex;
          gap: 6px;
        }
        .rv-mini-pill {
          background: #161b26;
          border: 1px solid rgba(255, 255, 255, 0.1);
          color: rgba(244, 245, 247, 0.72);
          border-radius: 8px;
          padding: 4px 8px;
          font-size: 11px;
          font-weight: 600;
          font-variant-numeric: tabular-nums;
          cursor: pointer;
        }
        .rv-mini-pill.active {
          background: #7c5cff;
          border-color: #8d70ff;
          color: #fff;
        }
        .rv-vol-range {
          width: 92px;
          accent-color: #a78bfa;
          cursor: pointer;
        }
        .rv-np-drawer-col {
          flex: 1;
          min-height: 140px;
          background: rgba(15, 19, 27, 0.9);
          border: 1px solid rgba(255, 255, 255, 0.08);
          border-radius: 16px;
          padding: 12px;
          overflow-y: auto;
          display: flex;
          flex-direction: column;
        }
        .rv-dock-tabs {
          display: grid;
          grid-template-columns: 1fr 1fr;
          gap: 6px;
          margin-bottom: 10px;
        }
        .rv-dock-tab {
          background: #161b26;
          border: 1px solid rgba(255, 255, 255, 0.08);
          color: rgba(244, 245, 247, 0.66);
          border-radius: 9px;
          padding: 6px 8px;
          font-size: 12px;
          font-weight: 600;
          cursor: pointer;
        }
        .rv-dock-tab.active {
          background: rgba(124, 92, 255, 0.22);
          border-color: rgba(167, 139, 250, 0.42);
          color: #f4f5f7;
        }
        .rv-q-list {
          display: grid;
          gap: 4px;
        }
        .rv-q-row {
          display: flex;
          align-items: center;
          gap: 10px;
          text-align: left;
          background: transparent;
          border: 1px solid transparent;
          color: #f4f5f7;
          padding: 6px 8px;
          border-radius: 11px;
          cursor: pointer;
          width: 100%;
        }
        .rv-q-row.current {
          background: rgba(124, 92, 255, 0.16);
          border-color: rgba(167, 139, 250, 0.34);
        }
        .rv-q-art {
          border-radius: 8px;
          object-fit: cover;
          flex-shrink: 0;
        }
        .rv-q-title {
          font-size: 13px;
          font-weight: 600;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .rv-q-sub {
          font-size: 11px;
          color: rgba(244, 245, 247, 0.6);
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .rv-lyrics-panel {
          display: grid;
          gap: 6px;
        }
        .rv-lyric-line {
          text-align: left;
          background: transparent;
          border: none;
          padding: 7px 10px;
          border-radius: 10px;
          color: rgba(244, 245, 247, 0.56);
          font-size: 14px;
          font-weight: 600;
          cursor: pointer;
        }
        .rv-lyric-line.active {
          background: rgba(124, 92, 255, 0.2);
          color: #e9ddff;
          font-size: 15.5px;
        }
        .rv-plain-lyrics {
          white-space: pre-wrap;
          font-family: inherit;
          font-size: 13.5px;
          line-height: 1.6;
          margin: 0;
        }
        .rv-muted {
          font-size: 12.5px;
          color: rgba(244, 245, 247, 0.56);
        }
        @media (max-width: 719px) {
          .rv-np-split {
            grid-template-columns: 1fr;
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
      className={`rv-sq-card ${active ? 'active' : ''}`}
      style={stripWidth ? { width: 134, flexShrink: 0 } : undefined}
    >
      <div className="rv-sq-art-box" onClick={onPlay}>
        <img
          src={track.artworkUrl || '/icons/icon-192.png'}
          alt={track.title}
          className="rv-sq-art"
        />
        {active && (
          <div className="rv-sq-badge">
            {isPlaying ? <EqualizerBars light /> : <PlayIcon size={14} />}
          </div>
        )}
      </div>
      <div className="rv-sq-meta-row">
        <div onClick={onPlay} style={{ minWidth: 0, flex: 1, cursor: 'pointer' }}>
          <div className="rv-sq-title" style={{ color: active ? '#a78bfa' : '#f4f5f7' }}>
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
          background: #10131b;
          border: 1px solid rgba(255, 255, 255, 0.07);
          border-radius: 14px;
          padding: 6px;
          display: grid;
          gap: 7px;
          transition-property: background-color, border-color, transform;
          transition-duration: 150ms;
        }
        .rv-sq-card.active {
          background: rgba(124, 92, 255, 0.1);
          border-color: rgba(167, 139, 250, 0.48);
        }
        .rv-sq-art-box {
          position: relative;
          width: 100%;
          aspect-ratio: 1;
          border-radius: 10px;
          overflow: hidden;
          cursor: pointer;
          outline: 1px solid rgba(255, 255, 255, 0.08);
          outline-offset: -1px;
        }
        .rv-sq-art {
          width: 100%;
          height: 100%;
          object-fit: cover;
          display: block;
        }
        .rv-sq-badge {
          position: absolute;
          right: 6px;
          bottom: 6px;
          width: 26px;
          height: 26px;
          border-radius: 999px;
          background: #7c5cff;
          color: #fff;
          display: flex;
          align-items: center;
          justify-content: center;
        }
        .rv-sq-meta-row {
          display: flex;
          align-items: center;
          gap: 4px;
        }
        .rv-sq-title {
          font-size: 12px;
          font-weight: 600;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .rv-sq-sub {
          font-size: 10.5px;
          color: rgba(244, 245, 247, 0.5);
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
  playlists?: Array<{ id: string; name: string }>;
  onAddToPlaylist?: (playlistId: string) => void;
}) {
  return (
    <div className={`rv-trow ${active ? 'active' : ''}`}>
      <div className="rv-trow-art-wrap" onClick={onPlay}>
        <img
          src={track.artworkUrl || '/icons/icon-192.png'}
          alt=""
          width={44}
          height={44}
          className="rv-trow-art"
        />
        {active && isPlaying && (
          <div className="rv-trow-eq">
            <EqualizerBars />
          </div>
        )}
      </div>

      <div className="rv-trow-meta" onClick={onPlay}>
        <div className="rv-trow-title" style={{ color: active ? '#a78bfa' : '#f4f5f7' }}>
          {track.title}
        </div>
        <div className="rv-trow-sub">
          {!compact && track.album ? `${track.artist} · ${track.album}` : track.artist}
        </div>
      </div>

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

      <button
        type="button"
        onClick={onQueue}
        className="rv-trow-btn"
        title={`Add ${track.title} to queue`}
        aria-label={`Add ${track.title} to queue`}
      >
        <QueueAddIcon size={18} />
      </button>

      <button
        type="button"
        onClick={onToggleLike}
        className={`rv-trow-btn ${liked ? 'liked' : ''}`}
        title={liked ? `Unlike ${track.title}` : `Like ${track.title}`}
        aria-label={liked ? `Unlike ${track.title}` : `Like ${track.title}`}
      >
        <HeartIcon size={18} filled={liked} />
      </button>

      <style jsx>{`
        .rv-trow {
          display: flex;
          align-items: center;
          gap: 10px;
          padding: 6px 9px;
          border-radius: 14px;
          border: 1px solid transparent;
          background: transparent;
          transition-property: background-color, border-color;
          transition-duration: 150ms;
        }
        .rv-trow:hover {
          background: rgba(255, 255, 255, 0.04);
        }
        .rv-trow.active {
          background: rgba(124, 92, 255, 0.13);
          border-color: rgba(167, 139, 250, 0.34);
        }
        .rv-trow-art-wrap {
          position: relative;
          width: 44px;
          height: 44px;
          flex-shrink: 0;
          border-radius: 9px;
          overflow: hidden;
          cursor: pointer;
          outline: 1px solid rgba(255, 255, 255, 0.08);
          outline-offset: -1px;
        }
        .rv-trow-art {
          width: 100%;
          height: 100%;
          object-fit: cover;
          display: block;
        }
        .rv-trow-eq {
          position: absolute;
          inset: 0;
          background: rgba(0, 0, 0, 0.48);
          display: flex;
          align-items: center;
          justify-content: center;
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
          color: rgba(244, 245, 247, 0.64);
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
          margin-top: 2px;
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
          width: 34px;
          height: 34px;
          border-radius: 10px;
          border: none;
          background: transparent;
          color: rgba(244, 245, 247, 0.65);
          display: inline-flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
          flex-shrink: 0;
        }
        .rv-trow-btn.liked {
          color: #a78bfa;
        }
      `}</style>
    </div>
  );
}

function EqualizerBars({ light }: { light?: boolean }) {
  return (
    <span className="rv-eq" aria-hidden="true">
      <span style={{ background: light ? '#fff' : '#a78bfa' }} />
      <span style={{ background: light ? '#fff' : '#a78bfa' }} />
      <span style={{ background: light ? '#fff' : '#a78bfa' }} />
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

function ChevronDownIcon({ size = 20 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round">
      <path d="m6 9 6 6 6-6" />
    </svg>
  );
}

function ExpandIcon({ size = 18 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <path d="M15 3h6v6M9 21H3v-6M21 3l-7 7M3 21l7-7" />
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
