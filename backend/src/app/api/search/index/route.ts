import { NextRequest, NextResponse } from 'next/server';
import { authenticateRequest } from '@/lib/auth';
import { applyCorsHeaders, corsPreflight } from '@/lib/cors';
import { checkRateLimit, getClientIp } from '@/lib/rateLimit';
import { IndexTrackRequestSchema } from '@/lib/search/schema';
import { getSearchService } from '@/lib/search/searchService';

export async function OPTIONS(req: NextRequest) {
  return corsPreflight(req);
}

export async function POST(req: NextRequest) {
  const claims = await authenticateRequest(req);
  if (!claims) {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'UNAUTHORIZED', message: 'Sign in required' } }, { status: 401 }),
    );
  }

  const clientIp = getClientIp(req.headers);
  if (!checkRateLimit(`search-index:${claims.userId}:${clientIp}`, 20, 60_000)) {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'RATE_LIMITED', message: 'Too many index requests' } }, { status: 429 }),
    );
  }
  let body: unknown;
  try {
    body = await req.json();
  } catch {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'INVALID_JSON', message: 'Malformed request body' } }, { status: 400 }),
    );
  }

  const parsed = IndexTrackRequestSchema.safeParse(body);
  if (!parsed.success) {
    return applyCorsHeaders(
      req,
      NextResponse.json(
        { error: { code: 'VALIDATION_ERROR', message: 'Invalid track payload for indexing' } },
        { status: 422 },
      ),
    );
  }

  const service = getSearchService();
  const track = await service.indexTrack(parsed.data);
  return applyCorsHeaders(
    req,
    NextResponse.json({ ok: true, trackId: track.id, vectorDim: track.vector.length }, { status: 201 }),
  );
}
