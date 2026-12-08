import { NextRequest, NextResponse } from 'next/server';
import { applyCorsHeaders, corsPreflight } from '@/lib/cors';
import { checkRateLimit, getClientIp } from '@/lib/rateLimit';
import { fetchHomeBrowseCatalog, searchOnlineCatalog } from '@/lib/stream/onlineCatalog';

export async function OPTIONS(req: NextRequest) {
  return corsPreflight(req);
}

export async function GET(req: NextRequest) {
  const ip = getClientIp(req.headers);
  if (!checkRateLimit(`catalog:${ip}`, 90, 60_000)) {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'RATE_LIMITED', message: 'Too many catalog requests' } }, { status: 429 }),
    );
  }

  const sp = req.nextUrl.searchParams;
  const q = sp.get('q')?.trim() ?? '';
  const limit = Math.max(1, Math.min(36, Number(sp.get('limit') ?? '24') || 24));

  const tracks = q ? await searchOnlineCatalog(q, limit) : await fetchHomeBrowseCatalog();
  return applyCorsHeaders(req, NextResponse.json({ query: q, count: tracks.length, tracks }));
}
