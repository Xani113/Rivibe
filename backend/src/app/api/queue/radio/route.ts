import { NextRequest, NextResponse } from 'next/server';
import { z } from 'zod';
import { applyCorsHeaders, corsPreflight } from '@/lib/cors';
import { checkRateLimit, getClientIp } from '@/lib/rateLimit';
import { fetchYoutubeMusicRadio } from '@/lib/stream/onlineCatalog';

const RadioRequestSchema = z.object({
  videoId: z.string().trim().max(40).optional().nullable(),
  playlistId: z.string().trim().max(120).optional().nullable(),
  params: z.string().trim().max(200).optional().nullable(),
  continuation: z.string().trim().max(500).optional().nullable(),
  title: z.string().trim().max(200).optional(),
  artist: z.string().trim().max(200).optional(),
  excludeVideoIds: z.array(z.string().max(40)).max(80).optional(),
  includeRelated: z.boolean().optional(),
  limit: z.coerce.number().int().min(4).max(50).default(30),
});

export async function OPTIONS(req: NextRequest) {
  return corsPreflight(req);
}

export async function POST(req: NextRequest) {
  const ip = getClientIp(req.headers);
  if (!checkRateLimit(`queue-radio:${ip}`, 90, 60_000)) {
    return applyCorsHeaders(
      req,
      NextResponse.json(
        { error: { code: 'RATE_LIMITED', message: 'Too many radio requests' } },
        { status: 429 },
      ),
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

  const parsed = RadioRequestSchema.safeParse(body);
  if (!parsed.success) {
    return applyCorsHeaders(
      req,
      NextResponse.json(
        { error: { code: 'VALIDATION_ERROR', message: 'Invalid radio request payload' } },
        { status: 422 },
      ),
    );
  }

  const radio = await fetchYoutubeMusicRadio(parsed.data);
  return applyCorsHeaders(req, NextResponse.json(radio));
}
