'use client';

import { useEffect, useMemo, useState } from 'react';
import type { CloudTrack } from '@/lib/types';
import { formatTime, useWebPlayer } from '@/lib/web/useWebPlayer';

type WebTab = 'home' | 'search' | 'library' | 'jam' | 'account';
type DrawerTab = 'queue' | 'lyrics';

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

  return (
    <div className="rv-shell">
      {/* Persistent audio elements (zero offline disk caching) */}
      <audio ref={player.audioRef} playsInline preload="auto" style={{ display: 'none' }} />
      <div
        ref={player.ytContainerRef}
        aria-hidden={player.playbackMode !== 'youtube_embed'}
        style={{
          position: 'fixed',
          right: 12,
          bottom: 150,
          width: player.playbackMode === 'youtube_embed' && player.isPlaying ? 180 : 1,
          height: player.playbackMode === 'youtube_embed' && player.isPlaying ? 102 : 1,
          opacity: player.playbackMode === 'youtube_embed' && player.isPlaying ? 0.92 : 0.001,
          pointerEvents: player.playbackMode === 'youtube_embed' && player.isPlaying ? 'auto' : 'none',
          borderRadius: 12,
          overflow: 'hidden',
          zIndex: 55,
          border:
            player.playbackMode === 'youtube_embed' && player.isPlaying
              ? '1px solid rgba(255,255,255,0.2)'
              : 'none',
        }}
      />

      {/* Desktop Sidebar */}
      <aside className="rv-sidebar">
        <div className="rv-brand">
          <img src="/icons/icon-192.png" alt="RiVibe" width={34} height={34} className="rv-logo" />
          <div>
            <div className="rv-brand-title">RiVibe</div>
            <div className="rv-brand-sub">Online Stream</div>
          </div>
        </div>

        <nav className="rv-side-nav">
          {(
            [
              ['home', 'Home'],
              ['search', 'Search'],
              ['library', 'Library'],
              ['jam', 'Shared Jam'],
              ['account', player.user ? player.user.displayName : 'Sign In'],
            ] as const
          ).map(([id, label]) => (
            <button
              key={id}
              type="button"
              onClick={() => setTab(id)}
              className={`rv-nav-btn ${tab === id ? 'active' : ''}`}
            >
              {label}
            </button>
          ))}
        </nav>

        <div className="rv-side-foot">
          {player.installPrompt && (
            <button type="button" onClick={() => void player.triggerInstallPrompt()} className="rv-install-btn">
              + Install Laptop App
            </button>
          )}
          <div className="rv-pill-row">
            <label className="rv-switch-label">
              <input
                type="checkbox"
                checked={player.autoplay}
                onChange={(e) => player.setAutoplay(e.target.checked)}
              />
              Autoplay Similar
            </label>
          </div>
        </div>
      </aside>

      {/* Main Content */}
      <main className="rv-main">
        <header className="rv-topbar">
          <div className="rv-topbar-left">
            <img src="/icons/icon-192.png" alt="" width={28} height={28} className="rv-logo rv-mobile-only" />
            <h1 className="rv-page-title">
              {tab === 'home' && 'Discover & Stream'}
              {tab === 'search' && 'Search Music'}
              {tab === 'library' && 'Your Library'}
              {tab === 'jam' && 'Shared Jam Queue'}
              {tab === 'account' && (player.user ? `Hi, ${player.user.displayName}` : 'RiVibe Cloud Sync')}
            </h1>
          </div>
          <div className="rv-topbar-actions">
            {player.installPrompt && (
              <button
                type="button"
                onClick={() => void player.triggerInstallPrompt()}
                className="rv-chip-btn rv-accent-chip"
              >
                Install App
              </button>
            )}
            <button
              type="button"
              onClick={() => setTab('account')}
              className="rv-avatar-btn"
              title="Account & Sync"
            >
              {(player.user?.displayName?.[0] ?? 'R').toUpperCase()}
            </button>
          </div>
        </header>

        {player.isIosSafariTip && (
          <div className="rv-ios-tip">
            <span>
              Install on iPhone: tap <strong>Share</strong> then <strong>Add to Home Screen</strong> for full-screen streaming.
            </span>
            <button type="button" onClick={() => player.setIsIosSafariTip(false)} aria-label="Dismiss tip">
              ✕
            </button>
          </div>
        )}

        {player.notice && (
          <div className="rv-toast" onClick={() => player.setNotice(null)}>
            {player.notice}
          </div>
        )}

        {tab === 'home' && (
          <section className="rv-section">
            <div className="rv-quick-search" onClick={() => setTab('search')}>
              Search any song, artist, or album online...
            </div>
            <h2 className="rv-section-title">Trending & For You</h2>
            {player.loadingHome ? (
              <div className="rv-muted">Loading live catalog...</div>
            ) : (
              <div className="rv-grid">
                {player.homeTracks.map((item) => (
                  <TrackCard
                    key={item.id}
                    track={item}
                    active={track?.id === item.id}
                    liked={likedIds.has(item.id)}
                    onPlay={() => void player.playTrack(item, player.homeTracks)}
                    onQueue={() => player.addToQueue(item)}
                    onToggleLike={() => void player.toggleLike(item)}
                  />
                ))}
              </div>
            )}
          </section>
        )}

        {tab === 'search' && (
          <section className="rv-section">
            <div className="rv-search-wrap">
              <input
                type="search"
                value={searchQuery}
                onChange={(e) => setSearchQuery(e.target.value)}
                placeholder="What do you want to listen to?"
                className="rv-search-input"
                autoFocus
              />
              {searchQuery && (
                <button type="button" onClick={() => setSearchQuery('')} className="rv-clear-btn">
                  Clear
                </button>
              )}
            </div>
            {searching && <div className="rv-muted">Searching YouTube Music, Audius & catalog...</div>}
            <div className="rv-list">
              {(searchResults.length > 0 ? searchResults : searchQuery.trim() ? [] : player.homeTracks).map((item) => (
                <TrackListRow
                  key={item.id}
                  track={item}
                  active={track?.id === item.id}
                  isPlaying={player.isPlaying && track?.id === item.id}
                  liked={likedIds.has(item.id)}
                  onPlay={() =>
                    void player.playTrack(item, searchResults.length > 0 ? searchResults : player.homeTracks)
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

        {tab === 'library' && (
          <section className="rv-section">
            {!player.user && (
              <div className="rv-card-banner">
                <div>
                  <strong>Sync with your Android APK</strong>
                  <div className="rv-muted">Sign in to load your cloud playlists and liked songs.</div>
                </div>
                <button type="button" className="rv-accent-btn" onClick={() => setTab('account')}>
                  Sign In
                </button>
              </div>
            )}

            {selectedPlaylist ? (
              <div>
                <button type="button" className="rv-back-link" onClick={() => setSelectedPlaylistId(null)}>
                  ← Back to Playlists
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
                    Create
                  </button>
                </form>

                <h2 className="rv-section-title">Playlists ({player.playlists.length})</h2>
                <div className="rv-pl-grid">
                  {player.playlists.map((pl) => (
                    <button
                      key={pl.id}
                      type="button"
                      className="rv-pl-card"
                      onClick={() => setSelectedPlaylistId(pl.id)}
                    >
                      <div className="rv-pl-name">{pl.name}</div>
                      <div className="rv-muted">{pl.tracks.length} tracks</div>
                    </button>
                  ))}
                </div>

                <h2 className="rv-section-title" style={{ marginTop: 22 }}>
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
                    <div className="rv-empty">Tap ♡ on any song to save it to Liked Songs.</div>
                  )}
                </div>
              </>
            )}
          </section>
        )}

        {tab === 'jam' && (
          <section className="rv-section">
            <div className="rv-card-banner" style={{ flexDirection: 'column', alignItems: 'flex-start', gap: 12 }}>
              <div>
                <strong>Host a Browser Jam Room</strong>
                <div className="rv-muted">
                  Share the link or code so friends on iPhone, Android, or Laptop can queue tracks live.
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

        {tab === 'account' && (
          <section className="rv-section">
            {player.user ? (
              <div className="rv-card-banner" style={{ flexDirection: 'column', alignItems: 'flex-start', gap: 10 }}>
                <div style={{ fontSize: 18, fontWeight: 700 }}>{player.user.displayName}</div>
                <div className="rv-muted">{player.user.email}</div>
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
                {authError && <div style={{ color: '#ff8e8e', fontSize: 13 }}>{authError}</div>}
                <button type="submit" disabled={authBusy} className="rv-accent-btn">
                  {authBusy ? 'Please wait...' : authMode === 'login' ? 'Sign In & Sync' : 'Create Account'}
                </button>
              </form>
            )}
          </section>
        )}
      </main>

      {/* Expanded Now Playing Sheet / Queue + Synced Lyrics */}
      {nowPlayingOpen && track && (
        <div className="rv-np-overlay">
          <div className="rv-np-header">
            <button type="button" className="rv-chip-btn" onClick={() => setNowPlayingOpen(false)}>
              ↓ Close
            </button>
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

          <div className="rv-np-body">
            <div className="rv-np-player-col">
              {track.artworkUrl && (
                <img src={track.artworkUrl} alt={track.title} className="rv-np-cover" />
              )}
              <div className="rv-np-meta">
                <div>
                  <div className="rv-np-title">{track.title}</div>
                  <div className="rv-np-artist">{track.artist}</div>
                </div>
                <button
                  type="button"
                  className="rv-heart-btn"
                  onClick={() => void player.toggleLike(track)}
                >
                  {likedIds.has(track.id) ? '♥' : '♡'}
                </button>
              </div>

              <div className="rv-seek-box">
                <input
                  type="range"
                  min={0}
                  max={Math.max(1, player.duration)}
                  value={Math.min(player.duration || 1, player.currentTime)}
                  onChange={(e) => player.seekTo(Number(e.target.value))}
                  className="rv-range"
                />
                <div className="rv-seek-times">
                  <span>{formatTime(player.currentTime)}</span>
                  <span>{formatTime(player.duration)}</span>
                </div>
              </div>

              <div className="rv-np-controls">
                <button
                  type="button"
                  className={`rv-icon-btn ${player.shuffle ? 'active' : ''}`}
                  onClick={() => player.setShuffle((s) => !s)}
                  title="Shuffle"
                >
                  🔀
                </button>
                <button type="button" className="rv-icon-btn" onClick={() => void player.prevTrack()}>
                  ⏮
                </button>
                <button type="button" className="rv-play-fab" onClick={() => void player.togglePlay()}>
                  {player.isLoadingStream ? '…' : player.isPlaying ? '⏸' : '▶'}
                </button>
                <button type="button" className="rv-icon-btn" onClick={() => void player.nextTrack(true)}>
                  ⏭
                </button>
                <button
                  type="button"
                  className={`rv-icon-btn ${player.repeatMode !== 'off' ? 'active' : ''}`}
                  onClick={() =>
                    player.setRepeatMode((m) => (m === 'off' ? 'all' : m === 'all' ? 'one' : 'off'))
                  }
                  title={`Repeat: ${player.repeatMode}`}
                >
                  {player.repeatMode === 'one' ? '🔂' : '🔁'}
                </button>
              </div>

              <div className="rv-speed-row">
                {[0.85, 1.0, 1.25].map((rate) => (
                  <button
                    key={rate}
                    type="button"
                    className={`rv-chip-btn ${player.playbackRate === rate ? 'rv-accent-chip' : ''}`}
                    onClick={() => player.setPlaybackRate(rate)}
                  >
                    {rate}x
                  </button>
                ))}
              </div>
            </div>

            <div className="rv-np-drawer-col">
              {drawerTab === 'queue' ? (
                <div className="rv-queue-panel">
                  <div className="rv-muted" style={{ marginBottom: 10 }}>
                    {player.autoplay ? 'Autoplaying similar music' : 'Up next in queue'}
                  </div>
                  <div className="rv-list">
                    {player.queue.map((item, idx) => (
                      <button
                        key={`${item.id}-${idx}`}
                        type="button"
                        onClick={() => void player.playAtQueueIndex(idx)}
                        className={`rv-q-row ${idx === player.queueIndex ? 'current' : ''}`}
                      >
                        <img
                          src={item.artworkUrl || '/icons/icon-192.png'}
                          alt=""
                          width={40}
                          height={40}
                          className="rv-row-art"
                        />
                        <div className="rv-row-meta">
                          <div className="rv-row-title">{item.title}</div>
                          <div className="rv-row-sub">{item.artist}</div>
                        </div>
                      </button>
                    ))}
                  </div>
                </div>
              ) : (
                <div className="rv-lyrics-panel">
                  {player.lyricsState.loading ? (
                    <div className="rv-muted">Loading synced lyrics...</div>
                  ) : player.lyricsState.syncedLines.length > 0 ? (
                    player.lyricsState.syncedLines.map((line, i) => (
                      <button
                        key={`${line.timeSec}-${i}`}
                        type="button"
                        onClick={() => player.seekTo(line.timeSec)}
                        className={`rv-lyric-line ${i === activeLyricIndex ? 'active' : ''}`}
                      >
                        {line.text}
                      </button>
                    ))
                  ) : (
                    <pre className="rv-plain-lyrics">
                      {player.lyricsState.lyrics ?? 'Lyrics are unavailable for this track.'}
                    </pre>
                  )}
                </div>
              )}
            </div>
          </div>
        </div>
      )}

      {/* Persistent Player Bar (Desktop & Mobile Sticky Above Tabs) */}
      {track && (
        <div className="rv-playerbar">
          <div className="rv-bar-progress" style={{ width: `${pct}%` }} />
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
            <button type="button" className="rv-icon-btn rv-desktop-only" onClick={() => void player.prevTrack()}>
              ⏮
            </button>
            <button type="button" className="rv-bar-play" onClick={() => void player.togglePlay()}>
              {player.isLoadingStream ? '…' : player.isPlaying ? '⏸' : '▶'}
            </button>
            <button type="button" className="rv-icon-btn" onClick={() => void player.nextTrack(true)}>
              ⏭
            </button>
            <input
              type="range"
              min={0}
              max={1}
              step={0.02}
              value={player.volume}
              onChange={(e) => player.setVolume(Number(e.target.value))}
              aria-label="Volume"
              className="rv-vol-slider rv-desktop-only"
            />
          </div>
        </div>
      )}

      {/* Mobile Bottom Navigation */}
      <nav className="rv-bottom-nav">
        {(
          [
            ['home', 'Home'],
            ['search', 'Search'],
            ['library', 'Library'],
            ['jam', 'Jam'],
          ] as const
        ).map(([id, label]) => (
          <button
            key={id}
            type="button"
            onClick={() => setTab(id)}
            className={`rv-bnav-btn ${tab === id ? 'active' : ''}`}
          >
            {label}
          </button>
        ))}
      </nav>

      <style jsx>{`
        .rv-shell {
          min-height: 100dvh;
          display: flex;
          background: radial-gradient(circle at top left, #241935 0%, #120e0b 48%);
          color: #fbf7f2;
        }
        .rv-sidebar {
          width: 240px;
          flex-shrink: 0;
          padding: 20px 14px 110px;
          border-right: 1px solid rgba(255, 255, 255, 0.08);
          display: flex;
          flex-direction: column;
          gap: 18px;
          background: rgba(12, 10, 14, 0.72);
        }
        .rv-brand {
          display: flex;
          align-items: center;
          gap: 10px;
          padding: 4px 8px;
        }
        .rv-logo {
          border-radius: 9px;
          object-fit: cover;
        }
        .rv-brand-title {
          font-size: 18px;
          font-weight: 800;
          letter-spacing: -0.02em;
        }
        .rv-brand-sub {
          font-size: 11px;
          color: #b7a8d6;
        }
        .rv-side-nav {
          display: grid;
          gap: 6px;
        }
        .rv-nav-btn {
          text-align: left;
          background: transparent;
          border: none;
          color: rgba(251, 247, 242, 0.74);
          padding: 10px 12px;
          border-radius: 10px;
          font-size: 14px;
          font-weight: 600;
          cursor: pointer;
        }
        .rv-nav-btn.active {
          background: rgba(167, 139, 250, 0.18);
          color: #fff;
        }
        .rv-side-foot {
          margin-top: auto;
          display: grid;
          gap: 10px;
          padding: 8px;
        }
        .rv-switch-label {
          display: flex;
          align-items: center;
          gap: 8px;
          font-size: 12.5px;
          color: rgba(251, 247, 242, 0.82);
          cursor: pointer;
        }
        .rv-install-btn {
          background: linear-gradient(135deg, #8b5cf6, #6d28d9);
          border: none;
          color: #fff;
          padding: 10px 12px;
          border-radius: 10px;
          font-weight: 700;
          cursor: pointer;
        }
        .rv-main {
          flex: 1;
          min-width: 0;
          padding: calc(env(safe-area-inset-top, 0px) + 14px) 18px calc(env(safe-area-inset-bottom, 0px) + 150px);
          overflow-y: auto;
        }
        .rv-topbar {
          display: flex;
          justify-content: space-between;
          align-items: center;
          gap: 12px;
          margin-bottom: 14px;
        }
        .rv-topbar-left {
          display: flex;
          align-items: center;
          gap: 10px;
        }
        .rv-page-title {
          margin: 0;
          font-size: 22px;
          font-weight: 800;
        }
        .rv-topbar-actions {
          display: flex;
          align-items: center;
          gap: 8px;
        }
        .rv-avatar-btn {
          width: 34px;
          height: 34px;
          border-radius: 999px;
          border: 1px solid rgba(196, 184, 255, 0.45);
          background: rgba(139, 92, 246, 0.28);
          color: #fff;
          font-weight: 800;
          cursor: pointer;
        }
        .rv-ios-tip {
          display: flex;
          justify-content: space-between;
          align-items: center;
          gap: 10px;
          background: rgba(139, 92, 246, 0.16);
          border: 1px solid rgba(167, 139, 250, 0.35);
          border-radius: 12px;
          padding: 10px 12px;
          font-size: 12.5px;
          margin-bottom: 14px;
        }
        .rv-ios-tip button {
          background: transparent;
          border: none;
          color: #fff;
          cursor: pointer;
          font-size: 14px;
        }
        .rv-toast {
          background: rgba(20, 24, 34, 0.96);
          border: 1px solid rgba(167, 139, 250, 0.45);
          padding: 9px 12px;
          border-radius: 10px;
          font-size: 12.5px;
          margin-bottom: 12px;
          cursor: pointer;
        }
        .rv-section {
          max-width: 1100px;
        }
        .rv-section-title {
          font-size: 17px;
          font-weight: 700;
          margin: 0 0 12px;
        }
        .rv-quick-search {
          background: rgba(255, 255, 255, 0.06);
          border: 1px solid rgba(255, 255, 255, 0.11);
          padding: 12px 14px;
          border-radius: 12px;
          color: rgba(251, 247, 242, 0.65);
          font-size: 14px;
          margin-bottom: 18px;
          cursor: pointer;
        }
        .rv-grid {
          display: grid;
          grid-template-columns: repeat(auto-fill, minmax(158px, 1fr));
          gap: 12px;
        }
        .rv-search-wrap {
          display: flex;
          gap: 8px;
          margin-bottom: 14px;
        }
        .rv-search-input,
        .rv-input {
          flex: 1;
          min-width: 0;
          padding: 11px 13px;
          border-radius: 12px;
          border: 1px solid rgba(255, 255, 255, 0.14);
          background: rgba(20, 22, 32, 0.9);
          color: #fbf7f2;
          font-size: 14px;
          outline: none;
        }
        .rv-clear-btn,
        .rv-chip-btn {
          background: rgba(255, 255, 255, 0.08);
          border: 1px solid rgba(255, 255, 255, 0.12);
          color: #fbf7f2;
          padding: 8px 12px;
          border-radius: 10px;
          font-size: 12.5px;
          font-weight: 600;
          cursor: pointer;
        }
        .rv-accent-chip,
        .rv-accent-btn {
          background: #7c3aed;
          border: 1px solid #8b5cf6;
          color: #fff;
          padding: 9px 14px;
          border-radius: 10px;
          font-size: 13px;
          font-weight: 700;
          cursor: pointer;
        }
        .rv-list {
          display: grid;
          gap: 6px;
        }
        .rv-card-banner {
          display: flex;
          justify-content: space-between;
          align-items: center;
          background: rgba(255, 255, 255, 0.05);
          border: 1px solid rgba(255, 255, 255, 0.1);
          border-radius: 14px;
          padding: 14px;
          margin-bottom: 14px;
        }
        .rv-auth-card {
          max-width: 400px;
          display: grid;
          gap: 10px;
          background: rgba(255, 255, 255, 0.04);
          border: 1px solid rgba(255, 255, 255, 0.1);
          border-radius: 16px;
          padding: 16px;
        }
        .rv-create-pl {
          display: flex;
          gap: 8px;
          margin-bottom: 18px;
        }
        .rv-pl-grid {
          display: grid;
          grid-template-columns: repeat(auto-fill, minmax(150px, 1fr));
          gap: 10px;
        }
        .rv-pl-card {
          text-align: left;
          background: rgba(255, 255, 255, 0.06);
          border: 1px solid rgba(255, 255, 255, 0.1);
          border-radius: 12px;
          padding: 12px;
          color: #fff;
          cursor: pointer;
        }
        .rv-pl-name {
          font-weight: 700;
          font-size: 14px;
          margin-bottom: 4px;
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
          color: #c4b5fd;
          cursor: pointer;
          padding: 0;
          font-size: 13px;
          font-weight: 600;
        }
        .rv-jam-code {
          font-size: 24px;
          font-weight: 800;
          letter-spacing: 0.1em;
          color: #7ee7b8;
        }
        .rv-muted {
          font-size: 12.5px;
          color: rgba(251, 247, 242, 0.64);
        }
        .rv-empty {
          padding: 28px;
          text-align: center;
          color: rgba(251, 247, 242, 0.6);
          font-size: 13.5px;
        }
        .rv-playerbar {
          position: fixed;
          left: 0;
          right: 0;
          bottom: 0;
          z-index: 40;
          background: rgba(16, 14, 22, 0.96);
          backdrop-filter: blur(18px);
          border-top: 1px solid rgba(255, 255, 255, 0.12);
          padding: 10px 16px calc(10px + env(safe-area-inset-bottom, 0px));
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 12px;
        }
        .rv-bar-progress {
          position: absolute;
          top: 0;
          left: 0;
          height: 2.5px;
          background: #a78bfa;
          transition: width 0.25s linear;
        }
        .rv-bar-left {
          display: flex;
          align-items: center;
          gap: 10px;
          min-width: 0;
          flex: 1;
          cursor: pointer;
        }
        .rv-row-art {
          border-radius: 8px;
          object-fit: cover;
          flex-shrink: 0;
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
          color: rgba(251, 247, 242, 0.66);
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .rv-bar-controls {
          display: flex;
          align-items: center;
          gap: 10px;
        }
        .rv-bar-play {
          width: 40px;
          height: 40px;
          border-radius: 999px;
          border: none;
          background: #fbf7f2;
          color: #120e0b;
          font-size: 16px;
          font-weight: 800;
          cursor: pointer;
        }
        .rv-vol-slider {
          width: 84px;
          accent-color: #a78bfa;
        }
        .rv-icon-btn {
          background: transparent;
          border: none;
          color: #fbf7f2;
          font-size: 18px;
          cursor: pointer;
          opacity: 0.88;
        }
        .rv-icon-btn.active {
          color: #a78bfa;
          opacity: 1;
        }
        .rv-np-overlay {
          position: fixed;
          inset: 0;
          z-index: 60;
          background: linear-gradient(180deg, #1e162a 0%, #0d0b10 100%);
          display: flex;
          flex-direction: column;
          padding: calc(env(safe-area-inset-top, 0px) + 14px) 18px calc(env(safe-area-inset-bottom, 0px) + 18px);
          overflow-y: auto;
        }
        .rv-np-header {
          display: flex;
          justify-content: space-between;
          align-items: center;
          margin-bottom: 16px;
        }
        .rv-tab-pills {
          display: flex;
          gap: 8px;
        }
        .rv-np-body {
          display: grid;
          grid-template-columns: 1fr 1fr;
          gap: 24px;
          max-width: 960px;
          width: 100%;
          margin: 0 auto;
          align-items: start;
        }
        .rv-np-player-col {
          display: grid;
          gap: 14px;
        }
        .rv-np-cover {
          width: min(340px, 82vw);
          aspect-ratio: 1;
          border-radius: 18px;
          object-fit: cover;
          margin: 0 auto;
          box-shadow: 0 20px 50px rgba(0, 0, 0, 0.55);
        }
        .rv-np-meta {
          display: flex;
          justify-content: space-between;
          align-items: center;
          gap: 10px;
        }
        .rv-np-title {
          font-size: 20px;
          font-weight: 800;
        }
        .rv-np-artist {
          font-size: 14px;
          color: rgba(251, 247, 242, 0.72);
        }
        .rv-heart-btn {
          background: rgba(255, 255, 255, 0.08);
          border: none;
          width: 40px;
          height: 40px;
          border-radius: 999px;
          color: #a78bfa;
          font-size: 20px;
          cursor: pointer;
        }
        .rv-range {
          width: 100%;
          accent-color: #a78bfa;
        }
        .rv-seek-times {
          display: flex;
          justify-content: space-between;
          font-size: 12px;
          color: rgba(251, 247, 242, 0.65);
        }
        .rv-np-controls {
          display: flex;
          justify-content: space-between;
          align-items: center;
          max-width: 300px;
          margin: 0 auto;
          width: 100%;
        }
        .rv-play-fab {
          width: 60px;
          height: 60px;
          border-radius: 999px;
          border: none;
          background: #fbf7f2;
          color: #120e0b;
          font-size: 22px;
          font-weight: 800;
          cursor: pointer;
        }
        .rv-speed-row {
          display: flex;
          justify-content: center;
          gap: 8px;
        }
        .rv-np-drawer-col {
          background: rgba(255, 255, 255, 0.04);
          border: 1px solid rgba(255, 255, 255, 0.09);
          border-radius: 16px;
          padding: 14px;
          max-height: 70dvh;
          overflow-y: auto;
        }
        .rv-q-row {
          display: flex;
          align-items: center;
          gap: 10px;
          text-align: left;
          background: transparent;
          border: none;
          color: #fbf7f2;
          padding: 8px;
          border-radius: 10px;
          cursor: pointer;
          width: 100%;
        }
        .rv-q-row.current {
          background: rgba(167, 139, 250, 0.2);
        }
        .rv-lyrics-panel {
          display: grid;
          gap: 8px;
        }
        .rv-lyric-line {
          text-align: left;
          background: transparent;
          border: none;
          padding: 8px 10px;
          border-radius: 10px;
          color: rgba(251, 247, 242, 0.56);
          font-size: 14.5px;
          font-weight: 600;
          cursor: pointer;
        }
        .rv-lyric-line.active {
          background: rgba(167, 139, 250, 0.2);
          color: #e9ddff;
          font-size: 16px;
        }
        .rv-plain-lyrics {
          white-space: pre-wrap;
          font-family: inherit;
          font-size: 14px;
          line-height: 1.6;
          margin: 0;
        }
        .rv-bottom-nav {
          display: none;
        }
        .rv-mobile-only {
          display: none;
        }

        @media (max-width: 767px) {
          .rv-sidebar,
          .rv-desktop-only {
            display: none;
          }
          .rv-mobile-only {
            display: block;
          }
          .rv-main {
            padding-bottom: calc(env(safe-area-inset-bottom, 0px) + 150px);
          }
          .rv-playerbar {
            bottom: calc(56px + env(safe-area-inset-bottom, 0px));
            padding: 8px 14px;
          }
          .rv-bottom-nav {
            position: fixed;
            left: 0;
            right: 0;
            bottom: 0;
            z-index: 45;
            height: calc(56px + env(safe-area-inset-bottom, 0px));
            padding-bottom: env(safe-area-inset-bottom, 0px);
            background: #0d0b10;
            border-top: 1px solid rgba(255, 255, 255, 0.09);
            display: grid;
            grid-template-columns: repeat(4, 1fr);
          }
          .rv-bnav-btn {
            background: transparent;
            border: none;
            color: rgba(251, 247, 242, 0.62);
            font-size: 12px;
            font-weight: 700;
            cursor: pointer;
          }
          .rv-bnav-btn.active {
            color: #c4b5fd;
          }
          .rv-np-body {
            grid-template-columns: 1fr;
          }
        }
      `}</style>
    </div>
  );
}

function TrackCard({
  track,
  active,
  liked,
  onPlay,
  onQueue,
  onToggleLike,
}: {
  track: CloudTrack;
  active: boolean;
  liked: boolean;
  onPlay: () => void;
  onQueue: () => void;
  onToggleLike: () => void;
}) {
  return (
    <div
      style={{
        background: active ? 'rgba(139,92,246,0.2)' : 'rgba(255,255,255,0.05)',
        border: `1px solid ${active ? 'rgba(167,139,250,0.45)' : 'rgba(255,255,255,0.08)'}`,
        borderRadius: 14,
        padding: 10,
        display: 'grid',
        gap: 8,
      }}
    >
      <div onClick={onPlay} style={{ cursor: 'pointer', position: 'relative' }}>
        <img
          src={track.artworkUrl || '/icons/icon-192.png'}
          alt={track.title}
          style={{ width: '100%', aspectRatio: '1', borderRadius: 10, objectFit: 'cover', display: 'block' }}
        />
      </div>
      <div onClick={onPlay} style={{ cursor: 'pointer', minWidth: 0 }}>
        <div
          style={{
            fontSize: 13.5,
            fontWeight: 700,
            whiteSpace: 'nowrap',
            overflow: 'hidden',
            textOverflow: 'ellipsis',
          }}
        >
          {track.title}
        </div>
        <div
          style={{
            fontSize: 11.5,
            color: 'rgba(251,247,242,0.65)',
            whiteSpace: 'nowrap',
            overflow: 'hidden',
            textOverflow: 'ellipsis',
          }}
        >
          {track.artist}
        </div>
      </div>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
        <button
          type="button"
          onClick={onQueue}
          style={{
            background: 'rgba(255,255,255,0.08)',
            border: 'none',
            color: '#fff',
            borderRadius: 8,
            padding: '4px 8px',
            fontSize: 11,
            cursor: 'pointer',
          }}
        >
          + Queue
        </button>
        <button
          type="button"
          onClick={onToggleLike}
          style={{
            background: 'transparent',
            border: 'none',
            color: liked ? '#a78bfa' : 'rgba(255,255,255,0.65)',
            fontSize: 16,
            cursor: 'pointer',
          }}
        >
          {liked ? '♥' : '♡'}
        </button>
      </div>
    </div>
  );
}

function TrackListRow({
  track,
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
    <div
      style={{
        display: 'flex',
        alignItems: 'center',
        gap: 10,
        padding: '8px 10px',
        borderRadius: 12,
        background: active ? 'rgba(139,92,246,0.18)' : 'rgba(255,255,255,0.03)',
      }}
    >
      <img
        src={track.artworkUrl || '/icons/icon-192.png'}
        alt=""
        width={44}
        height={44}
        style={{ borderRadius: 8, objectFit: 'cover', cursor: 'pointer', flexShrink: 0 }}
        onClick={onPlay}
      />
      <div style={{ flex: 1, minWidth: 0, cursor: 'pointer' }} onClick={onPlay}>
        <div
          style={{
            fontSize: 13.5,
            fontWeight: 700,
            color: active ? '#e9ddff' : '#fbf7f2',
            whiteSpace: 'nowrap',
            overflow: 'hidden',
            textOverflow: 'ellipsis',
          }}
        >
          {isPlaying ? '▶ ' : ''}
          {track.title}
        </div>
        <div
          style={{
            fontSize: 12,
            color: 'rgba(251,247,242,0.65)',
            whiteSpace: 'nowrap',
            overflow: 'hidden',
            textOverflow: 'ellipsis',
          }}
        >
          {track.artist} · {formatTime(track.durationSec)}
        </div>
      </div>
      {playlists && playlists.length > 0 && onAddToPlaylist && (
        <select
          aria-label={`Add ${track.title} to playlist`}
          defaultValue=""
          onChange={(e) => {
            if (e.target.value) {
              onAddToPlaylist(e.target.value);
              e.target.value = '';
            }
          }}
          style={{
            background: 'rgba(255,255,255,0.07)',
            color: '#fbf7f2',
            border: '1px solid rgba(255,255,255,0.12)',
            borderRadius: 8,
            padding: '4px 6px',
            fontSize: 11,
            maxWidth: 92,
          }}
        >
          <option value="">+ Playlist</option>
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
        style={{
          background: 'rgba(255,255,255,0.08)',
          border: 'none',
          color: '#fff',
          borderRadius: 8,
          padding: '5px 8px',
          fontSize: 11.5,
          cursor: 'pointer',
        }}
      >
        +Q
      </button>
      <button
        type="button"
        onClick={onToggleLike}
        style={{
          background: 'transparent',
          border: 'none',
          color: liked ? '#a78bfa' : 'rgba(255,255,255,0.65)',
          fontSize: 17,
          cursor: 'pointer',
        }}
      >
        {liked ? '♥' : '♡'}
      </button>
    </div>
  );
}
