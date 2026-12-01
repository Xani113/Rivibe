export default function BackendHomePage() {
  return (
    <main style={{ maxWidth: 720, margin: '48px auto', padding: '0 24px', lineHeight: 1.6 }}>
      <h1 style={{ color: '#f0c46c', marginBottom: 8 }}>RiVibe Cloud Sync API</h1>
      <p style={{ color: 'rgba(247,239,230,0.78)' }}>
        Next.js App Router backend serving SQLite-backed user accounts, custom playlists, and taste profile sync.
      </p>
      <ul style={{ color: 'rgba(247,239,230,0.84)' }}>
        <li><code>GET /api/health</code> — Server health & SQLite database readiness</li>
        <li><code>POST /api/auth/register</code>, <code>POST /api/auth/login</code>, <code>GET /api/auth/me</code></li>
        <li><code>GET|PUT /api/library</code> — Cloud taste profile, liked songs & playlists sync</li>
      </ul>
    </main>
  );
}
