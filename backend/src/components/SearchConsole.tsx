'use client';

import { useEffect, useRef, useState } from 'react';
import type {
  HybridSearchResponse,
  InstantSuggestionItem,
} from '@/lib/search/schema';

const VIBE_PRESETS = [
  'lofi music for late night coding',
  'high energy gym workout',
  'sad acoustic rainy heartbreak',
  'neon midnight drive synthwave',
];

export function SearchConsole() {
  const [query, setQuery] = useState('');
  const [vibeQuery, setVibeQuery] = useState('');
  const [dropdownOpen, setDropdownOpen] = useState(false);
  const [loading, setLoading] = useState(false);
  const [data, setData] = useState<HybridSearchResponse | null>(null);
  const seqRef = useRef(0);

  useEffect(() => {
    const cleanQ = query.trim();
    const cleanVibe = vibeQuery.trim();
    const seq = ++seqRef.current;
    if (!cleanQ && !cleanVibe) {
      setData(null);
      setDropdownOpen(false);
      setLoading(false);
      return;
    }

    const controller = new AbortController();
    const timer = setTimeout(async () => {
      setLoading(true);
      try {
        const mode = cleanVibe && !cleanQ ? 'vibe' : cleanQ && !cleanVibe ? 'text' : 'hybrid';
        const params = new URLSearchParams({
          q: cleanQ,
          vibe: cleanVibe,
          mode,
          limit: '20',
        });
        const res = await fetch(`/api/search/hybrid?${params.toString()}`, {
          signal: controller.signal,
        });
        if (!res.ok) return;
        const json = (await res.json()) as HybridSearchResponse;
        if (seq !== seqRef.current) return;
        setData(json);
        setDropdownOpen(true);
      } catch (err) {
        if ((err as { name?: string })?.name !== 'AbortError') {
          setData(null);
        }
      } finally {
        if (seq === seqRef.current) {
          setLoading(false);
        }
      }
    }, 90);

    return () => {
      clearTimeout(timer);
      controller.abort();
    };
  }, [query, vibeQuery]);

  const applySuggestion = (item: InstantSuggestionItem) => {
    setQuery(item.text);
    setDropdownOpen(true);
  };

  const categories = data?.categories;

  return (
    <section
      style={{
        display: 'grid',
        gap: 16,
        marginTop: 20,
      }}
    >
      <div
        style={{
          display: 'grid',
          gridTemplateColumns: 'repeat(auto-fit, minmax(260px, 1fr))',
          gap: 12,
        }}
      >
        <label style={{ display: 'grid', gap: 6 }}>
          <span style={{ fontSize: 12, fontWeight: 700, letterSpacing: '0.08em', color: '#c4b8ff' }}>
            NEURAL INSTANT SEARCH (BM25 + TYPO RECOVERY)
          </span>
          <input
            aria-label="Textual search"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            onFocus={() => data && setDropdownOpen(true)}
            placeholder='Try "Blinding Lites" or artist name...'
            style={{
              width: '100%',
              boxSizing: 'border-box',
              padding: '12px 14px',
              borderRadius: 12,
              border: '1px solid rgba(255,255,255,0.14)',
              background: '#141824',
              color: '#f7f7fb',
              fontSize: 14,
              outline: 'none',
            }}
          />
        </label>

        <label style={{ display: 'grid', gap: 6 }}>
          <span style={{ fontSize: 12, fontWeight: 700, letterSpacing: '0.08em', color: '#7ee7b8' }}>
            VIBE SEARCH (ANNOY VECTOR SPACE · COSINE SIMILARITY)
          </span>
          <input
            aria-label="Vibe search"
            value={vibeQuery}
            onChange={(e) => setVibeQuery(e.target.value)}
            onFocus={() => data && setDropdownOpen(true)}
            placeholder='e.g. "lofi music for late night coding"...'
            style={{
              width: '100%',
              boxSizing: 'border-box',
              padding: '12px 14px',
              borderRadius: 12,
              border: '1px solid rgba(126,231,184,0.28)',
              background: '#111a1b',
              color: '#f7f7fb',
              fontSize: 14,
              outline: 'none',
            }}
          />
        </label>
      </div>

      <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, alignItems: 'center' }}>
        <button
          type="button"
          onClick={() => {
            setQuery('Blinding Lites');
            setVibeQuery('');
          }}
          style={chipStyle('#7c5cff')}
        >
          Typo test: &quot;Blinding Lites&quot;
        </button>
        {VIBE_PRESETS.map((preset) => (
          <button
            key={preset}
            type="button"
            onClick={() => setVibeQuery(preset)}
            style={chipStyle('#1f6feb')}
          >
            Vibe: {preset}
          </button>
        ))}
        {(query || vibeQuery) && (
          <button
            type="button"
            onClick={() => {
              setQuery('');
              setVibeQuery('');
              setDropdownOpen(false);
            }}
            style={chipStyle('#444b5e')}
          >
            Clear
          </button>
        )}
      </div>

      {data?.correctedQuery && (
        <div
          style={{
            padding: '10px 14px',
            borderRadius: 10,
            background: 'rgba(124,92,255,0.14)',
            border: '1px solid rgba(124,92,255,0.35)',
            fontSize: 13,
          }}
        >
          Showing typo-corrected results for{' '}
          <strong style={{ color: '#c8bcff' }}>{data.correctedQuery}</strong>
          {typeof data.timingMs === 'number' && (
            <span style={{ opacity: 0.72 }}> · {data.timingMs} ms</span>
          )}
        </div>
      )}

      {dropdownOpen && categories && (
        <div
          role="listbox"
          aria-label="Instant search results dropdown"
          style={{
            background: '#10141f',
            border: '1px solid rgba(255,255,255,0.12)',
            borderRadius: 16,
            padding: 18,
            display: 'grid',
            gap: 18,
          }}
        >
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', fontSize: 12, opacity: 0.75 }}>
            <span>
              {loading ? 'Searching index...' : `Hybrid results (${data.mode}) · ${data.timingMs} ms`}
            </span>
            <button
              type="button"
              onClick={() => setDropdownOpen(false)}
              style={{ background: 'none', border: 'none', color: '#aab3c8', cursor: 'pointer' }}
            >
              Collapse
            </button>
          </div>

          {data.suggestions.length > 0 && (
            <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6 }}>
              {data.suggestions.map((s) => (
                <button
                  key={`${s.kind}-${s.text}`}
                  type="button"
                  onClick={() => applySuggestion(s)}
                  style={{
                    padding: '6px 10px',
                    borderRadius: 999,
                    border: '1px solid rgba(255,255,255,0.12)',
                    background: 'rgba(255,255,255,0.04)',
                    color: '#edf0f7',
                    fontSize: 12,
                    cursor: 'pointer',
                  }}
                >
                  {s.text} · <span style={{ opacity: 0.65 }}>{s.kind}</span>
                </button>
              ))}
            </div>
          )}

          {categories.topResult && (
            <div>
              <div style={sectionHeaderStyle}>TOP RESULT</div>
              <div
                style={{
                  marginTop: 8,
                  padding: 14,
                  borderRadius: 14,
                  background: 'linear-gradient(135deg, rgba(124,92,255,0.18), rgba(20,25,38,0.95))',
                  border: '1px solid rgba(196,184,255,0.28)',
                  display: 'flex',
                  justifyContent: 'space-between',
                  alignItems: 'center',
                  gap: 12,
                }}
              >
                <div>
                  <div style={{ fontSize: 17, fontWeight: 700 }}>{categories.topResult.title}</div>
                  <div style={{ fontSize: 13, opacity: 0.8 }}>{categories.topResult.subtitle}</div>
                  <div style={{ fontSize: 11, color: '#9ee7c5', marginTop: 4 }}>
                    {categories.topResult.matchedReason}
                  </div>
                </div>
                <span style={{ fontSize: 12, fontWeight: 700, color: '#c4b8ff' }}>
                  Score {categories.topResult.hybridScore.toFixed(2)}
                </span>
              </div>
            </div>
          )}

          {categories.songs.length > 0 && (
            <div>
              <div style={sectionHeaderStyle}>SONGS ({categories.songs.length})</div>
              <div style={{ display: 'grid', gap: 8, marginTop: 8 }}>
                {categories.songs.slice(0, 8).map((item) => (
                  <div
                    key={item.track.id}
                    style={{
                      display: 'flex',
                      justifyContent: 'space-between',
                      alignItems: 'center',
                      gap: 12,
                      padding: '10px 12px',
                      borderRadius: 10,
                      background: 'rgba(255,255,255,0.03)',
                    }}
                  >
                    <div>
                      <div style={{ fontWeight: 600, fontSize: 14 }}>{item.track.title}</div>
                      <div style={{ fontSize: 12, opacity: 0.72 }}>
                        {item.track.artist} · {item.track.album}
                      </div>
                    </div>
                    <div style={{ textAlign: 'right', fontSize: 11, opacity: 0.8 }}>
                      <div>
                        BM25 {item.scores.bm25Normalized.toFixed(2)} · Vec{' '}
                        {item.scores.vectorSimilarity.toFixed(2)} · CF{' '}
                        {item.scores.collaborativeScore.toFixed(2)}
                      </div>
                      <div style={{ color: '#c4b8ff', fontWeight: 700 }}>
                        Hybrid {item.scores.hybridScore.toFixed(3)}
                      </div>
                    </div>
                  </div>
                ))}
              </div>
            </div>
          )}

          {categories.artists.length > 0 && (
            <div>
              <div style={sectionHeaderStyle}>ARTISTS</div>
              <div style={{ display: 'flex', flexWrap: 'wrap', gap: 10, marginTop: 8 }}>
                {categories.artists.map((artist) => (
                  <div
                    key={artist.id}
                    style={{
                      padding: '8px 12px',
                      borderRadius: 10,
                      background: 'rgba(255,255,255,0.04)',
                      border: '1px solid rgba(255,255,255,0.08)',
                    }}
                  >
                    <div style={{ fontWeight: 600, fontSize: 13 }}>{artist.name}</div>
                    <div style={{ fontSize: 11, opacity: 0.7 }}>
                      {artist.genres.slice(0, 2).join(', ') || 'Artist'} · Pop {artist.popularity}
                    </div>
                  </div>
                ))}
              </div>
            </div>
          )}

          {categories.playlists.length > 0 && (
            <div>
              <div style={sectionHeaderStyle}>PLAYLISTS</div>
              <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(210px, 1fr))', gap: 10, marginTop: 8 }}>
                {categories.playlists.map((pl) => (
                  <div
                    key={pl.playlist.id}
                    style={{
                      padding: 10,
                      borderRadius: 10,
                      background: 'rgba(255,255,255,0.04)',
                      border: '1px solid rgba(255,255,255,0.08)',
                    }}
                  >
                    <div style={{ fontWeight: 600, fontSize: 13 }}>{pl.playlist.name}</div>
                    <div style={{ fontSize: 11, opacity: 0.72, marginTop: 2 }}>
                      {pl.playlist.description}
                    </div>
                    <div style={{ fontSize: 11, color: '#7ee7b8', marginTop: 4 }}>
                      Vec {pl.vectorSimilarity.toFixed(2)} · Hybrid {pl.hybridScore.toFixed(2)}
                    </div>
                  </div>
                ))}
              </div>
            </div>
          )}
        </div>
      )}
    </section>
  );
}

function chipStyle(accentHex: string): React.CSSProperties {
  return {
    padding: '7px 12px',
    borderRadius: 999,
    border: `1px solid ${accentHex}66`,
    background: `${accentHex}22`,
    color: '#f5f7fc',
    fontSize: 12,
    fontWeight: 600,
    cursor: 'pointer',
  };
}

const sectionHeaderStyle: React.CSSProperties = {
  fontSize: 11,
  fontWeight: 800,
  letterSpacing: '0.1em',
  color: '#9aa4bd',
};
