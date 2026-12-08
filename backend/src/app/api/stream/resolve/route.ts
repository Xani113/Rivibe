import { NextRequest, NextResponse } from 'next/server';
import { z } from 'zod';
import { applyCorsHeaders, corsPreflight } from '@/lib/cors';
import { checkRateLimit, getClientIp } from '@/lib/rateLimit';
import { resolvePlayableStream } from '@/lib/stream/streamResolver';

const ResolveRequestSchema = z.object({
  videoId: z.string().trim().max(40).optional().nullable(),
  audioUrl: z.string().trim().max(2000).optional().nullable(),
});

export async function OPTIONS(req: NextRequest) {
  return corsPreflight(req);
}

export async function GET(req: NextRequest) {
  const ip = getClientIp(req.headers);
  if (!checkRateLimit(`stream-resolve:${ip}`, 100, 60_000)) {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'RATE_LIMITED', message: 'Too many resolve requests' } }, { status: 429 }),
    );
  }

  const sp = req.nextUrl.searchParams;
  const parsed = ResolveRequestSchema.safeParse({
    videoId: sp.get('videoId'),
    audioUrl: sp.get('audioUrl'),
  });
  if (!parsed.success) {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'VALIDATION_ERROR', message: 'Invalid resolve query' } }, { status: 422 }),
    );
  }

  const resolved = await resolvePlayableStream(parsed.data);
  return applyCorsHeaders(req, NextResponse.json(resolved));
}

export async function POST(req: NextRequest) {
  const ip = getClientIp(req.headers);
  if (!checkRateLimit(`stream-resolve:${ip}`, 100, 60_000)) {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'RATE_LIMITED', message: 'Too many resolve requests' } }, { status: 429 }),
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

  const parsed = ResolveRequestSchema.safeParse(body);
  if (!parsed.success) {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'VALIDATION_ERROR', message: 'Invalid resolve body' } }, { status: 422 }),
    );
  }

  const resolved = await resolvePlayableStream(parsed.data);
  return applyCorsHeaders(req, NextResponse.json(resolved));
}
