import { NextRequest, NextResponse } from 'next/server';
import { applyCorsHeaders, corsPreflight } from '@/lib/cors';

export interface SyncedLyricLine {
  timeSec: number;
  text: string;
}

export function parseLrcLines(lrc: string): SyncedLyricLine[] {
  const out: SyncedLyricLine[] = [];
  const lineRe = /^\[(\d{1,3}):(\d{2})(?:\.(\d{1,3}))?\]\s*(.+)$/;
  for (const rawLine of lrc.split('\n')) {
    const match = lineRe.exec(rawLine.trim());
    if (!match) continue;
    const min = Number(match[1]);
    const sec = Number(match[2]);
    const fracRaw = match[3] ?? '0';
    const frac = fracRaw.length === 3 ? Number(fracRaw) / 1000 : Number(fracRaw) / 100;
    const text = match[4]?.trim() ?? '';
    if (!text) continue;
    out.push({ timeSec: Number((min * 60 + sec + frac).toFixed(2)), text });
  }
  return out.sort((a, b) => a.timeSec - b.timeSec);
}

export async function OPTIONS(req: NextRequest) {
  return corsPreflight(req);
}

export async function GET(req: NextRequest) {
  const sp = req.nextUrl.searchParams;
  const artist = sp.get('artist')?.trim() ?? '';
  const title = sp.get('title')?.trim() ?? '';
  if (!artist || !title) {
    return applyCorsHeaders(
      req,
      NextResponse.json({ artist, title, lyrics: null, syncedLines: [] }),
    );
  }

  interface LrcLibItem {
    plainLyrics?: string | null;
    syncedLyrics?: string | null;
  }
  const cleanTitle = title.replace(/\s*\([^)]*\)/g, '').trim() || title;
  const cleanArtist = artist.split(',')[0]?.trim() || artist;

  try {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 3500);
    const lrcRes = await fetch(
      `https://lrclib.net/api/get?artist_name=${encodeURIComponent(cleanArtist)}&track_name=${encodeURIComponent(cleanTitle)}`,
      { signal: controller.signal, cache: 'no-store' },
    ).finally(() => clearTimeout(timer));

    if (lrcRes.ok) {
      const row = (await lrcRes.json()) as LrcLibItem;
      const syncedLines = row.syncedLyrics ? parseLrcLines(row.syncedLyrics) : [];
      const lyrics = row.plainLyrics?.trim() || (syncedLines.length > 0 ? syncedLines.map((l) => l.text).join('\n') : null);
      if (lyrics || syncedLines.length > 0) {
        return applyCorsHeaders(req, NextResponse.json({ artist, title, lyrics, syncedLines, source: 'lrclib' }));
      }
    }
  } catch {
    // Fallback below
  }

  try {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 3000);
    const ovhRes = await fetch(
      `https://api.lyrics.ovh/v1/${encodeURIComponent(cleanArtist)}/${encodeURIComponent(cleanTitle)}`,
      { signal: controller.signal, cache: 'no-store' },
    ).finally(() => clearTimeout(timer));
    if (ovhRes.ok) {
      const data = (await ovhRes.json()) as { lyrics?: string };
      if (data.lyrics?.trim()) {
        return applyCorsHeaders(
          req,
          NextResponse.json({
            artist,
            title,
            lyrics: data.lyrics.trim(),
            syncedLines: [],
            source: 'lyrics.ovh',
          }),
        );
      }
    }
  } catch {
    // Fall through cleanly
  }

  return applyCorsHeaders(req, NextResponse.json({ artist, title, lyrics: null, syncedLines: [], source: 'none' }));
}
