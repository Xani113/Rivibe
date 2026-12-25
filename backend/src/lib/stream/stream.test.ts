import fs from 'node:fs';
import path from 'node:path';
import { describe, it, expect } from 'vitest';
import { NextRequest } from 'next/server';
import { isAllowedProxyAudioUrl, resolvePlayableStream } from '@/lib/stream/streamResolver';
import { parseYoutubeMusicNextPayload } from '@/lib/stream/onlineCatalog';
import { GET as proxyGet } from '@/app/api/stream/proxy/route';
import { POST as resolvePost } from '@/app/api/stream/resolve/route';
import { parseLrcLines } from '@/app/api/lyrics/route';
import manifest from '@/app/manifest';

describe('streamResolver SSRF allowlist & direct resolution', () => {
  it('allows HTTPS audio CDN hosts and rejects HTTP or private/non-allowlisted URLs', () => {
    expect(isAllowedProxyAudioUrl('https://rr1---sn-a5mlrnls.googlevideo.com/videoplayback')).toBe(true);
    expect(isAllowedProxyAudioUrl('https://audio-ssl.mzstatic.com/itunes-assets/Music/test.m4a')).toBe(true);
    expect(isAllowedProxyAudioUrl('https://creatornode.audius.co/tracks/cid/stream')).toBe(true);
    expect(isAllowedProxyAudioUrl('https://dn1.thestratos.net/tracks/cid/stream')).toBe(true);

    // Reject non-HTTPS, localhost, private IPv4/IPv6, link-local metadata, and untrusted hosts
    expect(isAllowedProxyAudioUrl('http://audio-ssl.mzstatic.com/test.m4a')).toBe(false);
    expect(isAllowedProxyAudioUrl('https://localhost/audio.m4a')).toBe(false);
    expect(isAllowedProxyAudioUrl('https://127.0.0.1/audio.m4a')).toBe(false);
    expect(isAllowedProxyAudioUrl('https://10.0.0.1/audio.m4a')).toBe(false);
    expect(isAllowedProxyAudioUrl('https://192.168.1.5/audio.m4a')).toBe(false);
    expect(isAllowedProxyAudioUrl('https://169.254.169.254/latest/meta-data')).toBe(false);
    expect(isAllowedProxyAudioUrl('https://[::1]/audio.m4a')).toBe(false);
    expect(isAllowedProxyAudioUrl('https://evil.example.com/audio.m4a')).toBe(false);
    expect(isAllowedProxyAudioUrl('not-a-valid-url')).toBe(false);
  });

  it('resolves allowlisted direct audio URLs to the no-store proxy endpoint', async () => {
    const directUrl = 'https://audio-ssl.mzstatic.com/itunes-assets/preview.m4a';
    const resolved = await resolvePlayableStream({
      videoId: null,
      audioUrl: directUrl,
    });

    expect(resolved).toEqual({
      mode: 'audio',
      streamUrl: `/api/stream/proxy?url=${encodeURIComponent(directUrl)}`,
      videoId: undefined,
      mimeType: 'audio/mp4',
      sourceType: 'direct',
    });
  });

  it('falls back safely when neither videoId nor direct audioUrl is provided', async () => {
    const resolved = await resolvePlayableStream({ videoId: null, audioUrl: null });
    expect(resolved).toEqual({
      mode: 'youtube_embed',
      streamUrl: null,
      sourceType: 'iframe_fallback',
    });
  });
});

describe('/api/stream/proxy and /api/stream/resolve route handlers', () => {
  it('returns 403 for missing, HTTP, private IP, or non-allowlisted proxy targets', async () => {
    const cases = [
      'http://localhost:3000/api/stream/proxy',
      'http://localhost:3000/api/stream/proxy?url=http://audio-ssl.mzstatic.com/test.m4a',
      'http://localhost:3000/api/stream/proxy?url=https://127.0.0.1/secret',
      'http://localhost:3000/api/stream/proxy?url=https://192.168.1.50/secret',
      'http://localhost:3000/api/stream/proxy?url=https://evil.example.com/stream.mp3',
    ];

    for (const url of cases) {
      const req = new NextRequest(url);
      const res = await proxyGet(req);
      expect(res.status).toBe(403);
    }
  });

  it('resolves valid POST body and rejects invalid payloads', async () => {
    const directUrl = 'https://creatornode.audius.co/tracks/abc123/stream';
    const validReq = new NextRequest('http://localhost:3000/api/stream/resolve', {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-forwarded-for': '198.51.100.42' },
      body: JSON.stringify({ audioUrl: directUrl }),
    });
    const validRes = await resolvePost(validReq);
    expect(validRes.status).toBe(200);
    const json = (await validRes.json()) as { mode: string; streamUrl: string; sourceType: string };
    expect(json.mode).toBe('audio');
    expect(json.sourceType).toBe('direct');
    expect(json.streamUrl).toBe(`/api/stream/proxy?url=${encodeURIComponent(directUrl)}`);

    const badJsonReq = new NextRequest('http://localhost:3000/api/stream/resolve', {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-forwarded-for': '198.51.100.42' },
      body: '{invalid-json',
    });
    expect((await resolvePost(badJsonReq)).status).toBe(400);

    const oversizedReq = new NextRequest('http://localhost:3000/api/stream/resolve', {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-forwarded-for': '198.51.100.42' },
      body: JSON.stringify({ videoId: 'x'.repeat(60) }),
    });
    expect((await resolvePost(oversizedReq)).status).toBe(422);
  });
});

describe('synced LRC lyrics parser & network-only PWA config', () => {
  it('parses [mm:ss.xx] and [mm:ss.xxx] timestamps in ascending order', () => {
    const parsed = parseLrcLines(
      ['[01:05.500] Second chorus', '[00:12.34] First line', '[00:15.00] ', '[invalid] skip'].join('\n'),
    );
    expect(parsed).toEqual([
      { timeSec: 12.34, text: 'First line' },
      { timeSec: 65.5, text: 'Second chorus' },
    ]);
  });

  it('exposes standalone PWA manifest and strictly network-only service worker', () => {
    const m = manifest();
    expect(m.display).toBe('standalone');
    expect(m.start_url).toBe('/');
    expect(m.theme_color).toBe('#120e0b');
    expect(m.icons).toEqual(
      expect.arrayContaining([
        expect.objectContaining({ src: '/icons/icon-192.png', sizes: '192x192' }),
        expect.objectContaining({ src: '/icons/icon-512.png', sizes: '512x512' }),
      ]),
    );

    const swPath = path.resolve(process.cwd(), 'public', 'sw.js');
    const swText = fs.readFileSync(swPath, 'utf8');
    expect(swText).not.toContain('caches.open');
    expect(swText).not.toContain('cache.put');
    expect(swText).toContain('fetch(event.request)');

    const webPlayerPath = path.resolve(process.cwd(), 'src', 'components', 'WebPlayerApp.tsx');
    const webPlayerSrc = fs.readFileSync(webPlayerPath, 'utf8');
    expect(webPlayerSrc).toContain("pointerEvents: 'none'");
    expect(webPlayerSrc).toContain('#090b10');
    expect(webPlayerSrc).toContain('rv-watch-overlay');
    // Card artwork & strip sizing regression guard (prevents high-res covers breaking cards/strips)
    expect(webPlayerSrc).toContain('grid-template-columns: minmax(0, 1fr);');
    expect(webPlayerSrc).toContain('align-items: flex-start;');
    expect(webPlayerSrc).toMatch(/\.rv-sq-art\s*\{[\s\S]*?position:\s*absolute;\s*inset:\s*0;/);
    expect(webPlayerSrc).toContain('fallbackYtPlaceholderOnLoad');
    // Mobile Chrome / Safari Android APK UI layout guards
    expect(webPlayerSrc).toContain('rv-mobile-topbar');
    expect(webPlayerSrc).toContain('rv-mobile-shuffle-fab');
    expect(webPlayerSrc).toContain('rv-mobile-np-controls');
    expect(webPlayerSrc).toContain('grid-template-columns: repeat(3, minmax(0, 1fr));');
    // OLED, accent picker, live format badge, and glow lyrics guards
    expect(webPlayerSrc).toContain('Pure Black (OLED)');
    expect(webPlayerSrc).toContain('rv-format-badge');
    expect(webPlayerSrc).toContain('ACCENT_PRESETS');
    expect(webPlayerSrc).toContain('text-shadow:');
  });

  it('parses YouTube Music Up Next, RDAMVM automix, continuation, and related tab cleanly', () => {
    const mockNextResponse = {
      contents: {
        singleColumnMusicWatchNextResultsRenderer: {
          tabbedRenderer: {
            watchNextTabbedResultsRenderer: {
              tabs: [
                {
                  tabRenderer: {
                    content: {
                      musicQueueRenderer: {
                        content: {
                          playlistPanelRenderer: {
                            contents: [
                              {
                                playlistPanelVideoRenderer: {
                                  videoId: 'cQq6iLF66Gc',
                                  title: { runs: [{ text: 'Alfaaz' }] },
                                  longBylineText: {
                                    runs: [
                                      { text: 'Hamza Malik' },
                                      { text: ' • ' },
                                      { text: '3:05' },
                                    ],
                                  },
                                  lengthText: { runs: [{ text: '3:05' }] },
                                  thumbnail: {
                                    thumbnails: [{ url: 'https://i.ytimg.com/vi/cQq6iLF66Gc/hqdefault.jpg' }],
                                  },
                                },
                              },
                              {
                                automixPreviewVideoRenderer: {
                                  content: {
                                    automixPlaylistVideoRenderer: {
                                      navigationEndpoint: {
                                        watchPlaylistEndpoint: {
                                          playlistId: 'RDAMVMcQq6iLF66Gc',
                                          params: 'wAEB',
                                        },
                                      },
                                    },
                                  },
                                },
                              },
                            ],
                            continuations: [{ nextRadioContinuationData: { continuation: 'CONT_TOKEN_123' } }],
                          },
                        },
                      },
                    },
                  },
                },
                { tabRenderer: { title: 'Lyrics' } },
                { tabRenderer: { endpoint: { browseEndpoint: { browseId: 'MPTRt_RELATED_99' } } } },
              ],
            },
          },
        },
      },
    };

    const parsed = parseYoutubeMusicNextPayload(mockNextResponse, { videoId: 'cQq6iLF66Gc' });
    expect(parsed.tracks).toHaveLength(1);
    expect(parsed.tracks[0]?.youtubeVideoId).toBe('cQq6iLF66Gc');
    expect(parsed.tracks[0]?.artist).toBe('Hamza Malik');
    expect(parsed.tracks[0]?.durationSec).toBe(185);
    expect(parsed.automixEndpoint).toEqual({
      videoId: 'cQq6iLF66Gc',
      playlistId: 'RDAMVMcQq6iLF66Gc',
      params: 'wAEB',
    });
    expect(parsed.continuation).toBe('CONT_TOKEN_123');
    expect(parsed.relatedBrowseId).toBe('MPTRt_RELATED_99');
  });
});
