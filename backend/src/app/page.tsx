import { SearchConsole } from '@/components/SearchConsole';

export default function BackendHomePage() {
  return (
    <main style={{ maxWidth: 960, margin: '36px auto', padding: '0 24px 64px', lineHeight: 1.6 }}>
      <h1 style={{ color: '#c4b8ff', marginBottom: 6 }}>RiVibe Semantic &amp; Textual Search Engine</h1>
      <p style={{ color: 'rgba(247,239,230,0.78)', marginTop: 0 }}>
        Next.js App Router backend serving SQLite-backed accounts, cloud playlists, BM25 inverted index with
        typo recovery, and Annoy 16D vector vibe search.
      </p>
      <ul style={{ color: 'rgba(247,239,230,0.84)', fontSize: 13.5 }}>
        <li><code>GET /api/health</code> — Server health &amp; SQLite database readiness</li>
        <li><code>GET /api/search/instant?q=Blinding+Lites</code> — Neural instant search, prefix trie &amp; BM25 typo auto-correction</li>
        <li><code>GET|POST /api/search/semantic</code> — Natural-language 16D Annoy vector similarity (Top 20 in ms)</li>
        <li><code>GET|POST /api/search/hybrid</code> — Blended BM25 + Annoy vector + collaborative filtering ranking</li>
        <li><code>POST /api/search/index</code> — Index custom tracks and rebuild live inverted/vector indexes</li>
      </ul>
      <SearchConsole />
    </main>
  );
}
