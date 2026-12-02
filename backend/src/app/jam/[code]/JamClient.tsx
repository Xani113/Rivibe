'use client';

import { useCallback, useEffect, useState } from 'react';
import type { CloudTrack } from '@/lib/types';

interface JamContribution {
  id: string;
  guestName: string;
  track: CloudTrack;
  addedAt: number;
}

interface JamSessionPublic {
  code: string;
  hostName: string;
  currentTrack: CloudTrack | null;
  queue: CloudTrack[];
  contributions: JamContribution[];
  updatedAt: number;
}

interface SearchSongHit {
  track: CloudTrack;
}

export default function JamClient({ code }: { code: string }) {
  const [session, setSession] = useState<JamSessionPublic | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [guestName, setGuestName] = useState('Friend');
  const [query, setQuery] = useState('');
  const [hits, setHits] = useState<CloudTrack[]>([]);
  const [submittingId, setSubmittingId] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  const fetchSession = useCallback(async () => {
    try {
      const res = await fetch(`/api/jam/${encodeURIComponent(code)}`, { cache: 'no-store' });
      if (!res.ok) {
        setSession(null);
        setError('This Jam session has ended or could not be found.');
        return;
      }
      const data = (await res.json()) as { session?: JamSessionPublic };
      if (data.session) {
        setSession(data.session);
        setError(null);
      }
    } catch {
      setError('Unable to reach RiVibe Jam server.');
    } finally {
      setLoading(false);
    }
  }, [code]);

  useEffect(() => {
    void fetchSession();
    const timer = window.setInterval(() => {
      void fetchSession();
    }, 3000);
    return () => window.clearInterval(timer);
  }, [fetchSession]);

  useEffect(() => {
    const clean = query.trim();
    if (clean.length < 2) {
      setHits([]);
      return;
    }
    const controller = new AbortController();
    const timer = window.setTimeout(async () => {
      try {
        const res = await fetch(`/api/search/instant?q=${encodeURIComponent(clean)}&limit=8`, {
          signal: controller.signal,
        });
        if (!res.ok) return;
        const data = (await res.json()) as { categories?: { songs?: SearchSongHit[] } };
        setHits((data.categories?.songs ?? []).map((s) => s.track));
      } catch {
        // Ignore abort / transient search errors
      }
    }, 220);
    return () => {
      controller.abort();
      window.clearTimeout(timer);
    };
  }, [query]);

  async function queueTrack(track: CloudTrack) {
    if (submittingId) return;
    setSubmittingId(track.id);
    setNotice(null);
    try {
      const res = await fetch(`/api/jam/${encodeURIComponent(code)}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          guestName: guestName.trim() || 'Guest',
          track,
        }),
      });
      if (!res.ok) {
        setNotice('Could not add song to Jam queue.');
        return;
      }
      const data = (await res.json()) as { session?: JamSessionPublic };
      if (data.session) setSession(data.session);
      setNotice(`Queued "${track.title}"`);
      setQuery('');
      setHits([]);
    } catch {
      setNotice('Network error while adding track.');
    } finally {
      setSubmittingId(null);
    }
  }

  async function queueCustomSong() {
    const raw = query.trim();
    if (!raw) return;
    const parts = raw.split(/\s+-\s+/);
    const title = (parts[0] ?? raw).trim();
    const artist = (parts[1] ?? 'Requested Song').trim();
    const customTrack: CloudTrack = {
      id: `req-${Date.now().toString(36)}`,
      title,
      artist,
      album: 'Jam Request',
      artworkUrl: '',
      audioUrl: null,
      streamType: 'none',
      durationSec: 200,
      genres: ['Music'],
      moods: ['all'],
      source: 'jam-guest',
    };
    await queueTrack(customTrack);
  }

  return (
    <main style={{ maxWidth: 540, margin: '0 auto', padding: '24px 16px 64px', minHeight: '100vh' }}>
      <header style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 20 }}>
        <div>
          <div style={{ fontSize: 12, letterSpacing: 1.4, color: '#a78bfa', fontWeight: 700 }}>RIVIBE JAM</div>
          <h1 style={{ margin: '4px 0 0', fontSize: 22 }}>
            {session ? `${session.hostName}'s Room` : `Room ${code}`}
          </h1>
        </div>
        <span
          style={{
            background: '#1e1b2e',
            border: '1px solid #4c3b80',
            padding: '6px 12px',
            borderRadius: 999,
            fontFamily: 'monospace',
            fontWeight: 700,
            letterSpacing: 1.5,
          }}
        >
          {code}
        </span>
      </header>

      {loading ? (
        <p style={{ color: '#a3a3b5' }}>Connecting to Jam session...</p>
      ) : error || !session ? (
        <div style={{ padding: 20, borderRadius: 16, background: '#191622', border: '1px solid #30283d' }}>
          <p style={{ margin: 0 }}>{error ?? 'Room unavailable'}</p>
        </div>
      ) : (
        <>
          {session.currentTrack && (
            <section
              style={{
                padding: 16,
                borderRadius: 18,
                background: 'linear-gradient(135deg, #211838, #14121d)',
                border: '1px solid #3b2d61',
                marginBottom: 20,
              }}
            >
              <div style={{ fontSize: 11, textTransform: 'uppercase', letterSpacing: 1.2, color: '#c4b5fd' }}>
                Now Playing
              </div>
              <div style={{ fontSize: 18, fontWeight: 700, marginTop: 6 }}>{session.currentTrack.title}</div>
              <div style={{ fontSize: 14, color: '#b8b4cc', marginTop: 2 }}>{session.currentTrack.artist}</div>
            </section>
          )}

          <section
            style={{
              padding: 16,
              borderRadius: 18,
              background: '#171521',
              border: '1px solid #2b263d',
              marginBottom: 20,
            }}
          >
            <div style={{ fontSize: 13, fontWeight: 700, marginBottom: 10 }}>Add a Song to the Party Queue</div>
            <input
              value={guestName}
              onChange={(e) => setGuestName(e.target.value)}
              placeholder="Your name"
              style={{
                width: '100%',
                boxSizing: 'border-box',
                padding: '10px 12px',
                borderRadius: 10,
                background: '#0f0e16',
                color: '#f5f5f7',
                border: '1px solid #2f2a42',
                marginBottom: 8,
              }}
            />
            <div style={{ display: 'flex', gap: 8 }}>
              <input
                value={query}
                onChange={(e) => setQuery(e.target.value)}
                placeholder="Search song or type Title - Artist"
                style={{
                  flex: 1,
                  padding: '10px 12px',
                  borderRadius: 10,
                  background: '#0f0e16',
                  color: '#f5f5f7',
                  border: '1px solid #2f2a42',
                }}
              />
              <button
                type="button"
                onClick={() => void queueCustomSong()}
                disabled={query.trim().length < 2 || submittingId !== null}
                style={{
                  padding: '10px 14px',
                  borderRadius: 10,
                  border: 'none',
                  background: '#7c3aed',
                  color: '#fff',
                  fontWeight: 600,
                  cursor: 'pointer',
                }}
              >
                Request
              </button>
            </div>
            {notice && <p style={{ fontSize: 12, color: '#a78bfa', margin: '8px 0 0' }}>{notice}</p>}

            {hits.length > 0 && (
              <div style={{ marginTop: 12, display: 'grid', gap: 8 }}>
                {hits.map((track) => (
                  <div
                    key={track.id}
                    style={{
                      display: 'flex',
                      justifyContent: 'space-between',
                      alignItems: 'center',
                      padding: '8px 10px',
                      borderRadius: 10,
                      background: '#12101a',
                    }}
                  >
                    <div style={{ minWidth: 0, paddingRight: 8 }}>
                      <div style={{ fontSize: 14, fontWeight: 600, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                        {track.title}
                      </div>
                      <div style={{ fontSize: 12, color: '#9c98b0' }}>{track.artist}</div>
                    </div>
                    <button
                      type="button"
                      onClick={() => void queueTrack(track)}
                      disabled={submittingId === track.id}
                      style={{
                        padding: '6px 12px',
                        borderRadius: 999,
                        border: 'none',
                        background: '#6d28d9',
                        color: '#fff',
                        fontSize: 12,
                        fontWeight: 600,
                        cursor: 'pointer',
                      }}
                    >
                      + Queue
                    </button>
                  </div>
                ))}
              </div>
            )}
          </section>

          {session.contributions.length > 0 && (
            <section style={{ marginBottom: 20 }}>
              <h2 style={{ fontSize: 14, color: '#c4b5fd', marginBottom: 8 }}>Incoming Guest Requests</h2>
              {session.contributions.map((item) => (
                <div
                  key={item.id}
                  style={{
                    padding: '10px 12px',
                    borderRadius: 12,
                    background: '#191626',
                    border: '1px solid #352b54',
                    marginBottom: 8,
                  }}
                >
                  <div style={{ fontSize: 14, fontWeight: 600 }}>{item.track.title}</div>
                  <div style={{ fontSize: 12, color: '#a8a2bf' }}>
                    {item.track.artist} · Queued by {item.guestName}
                  </div>
                </div>
              ))}
            </section>
          )}

          <section>
            <h2 style={{ fontSize: 14, color: '#9c98b0', marginBottom: 8 }}>
              Up Next ({session.queue.length})
            </h2>
            {session.queue.slice(0, 20).map((t, i) => (
              <div
                key={`${t.id}-${i}`}
                style={{
                  padding: '9px 12px',
                  borderRadius: 10,
                  background: '#14121c',
                  marginBottom: 6,
                }}
              >
                <div style={{ fontSize: 13.5, fontWeight: 600 }}>{t.title}</div>
                <div style={{ fontSize: 12, color: '#8f8ba3' }}>{t.artist}</div>
              </div>
            ))}
          </section>
        </>
      )}
    </main>
  );
}
