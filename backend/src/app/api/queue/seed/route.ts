import { NextRequest, NextResponse } from 'next/server';
import { z } from 'zod';
import { applyCorsHeaders, corsPreflight } from '@/lib/cors';
import { QueueSeedRequestSchema } from '@/lib/queue/schema';
import { getRollingQueueService } from '@/lib/queue/rollingQueueService';

const SeedGetQuerySchema = z.object({
  seedTrackId: z.string().trim().min(1).max(200).default('trk-blinding-lights'),
  limit: z.coerce.number().int().min(1).max(50).default(30),
});

export async function OPTIONS(req: NextRequest) {
  return corsPreflight(req);
}

export async function GET(req: NextRequest) {
  const sp = req.nextUrl.searchParams;
  const service = getRollingQueueService();
  const sessionId = sp.get('sessionId')?.trim();

  if (sessionId) {
    const window = await service.getSessionWindow(sessionId);
    if (!window) {
      return applyCorsHeaders(
        req,
        NextResponse.json({ error: { code: 'NOT_FOUND', message: 'Queue session not found' } }, { status: 404 }),
      );
    }
    return applyCorsHeaders(req, NextResponse.json(window));
  }

  const parsedQuery = SeedGetQuerySchema.safeParse({
    seedTrackId: sp.get('seedTrackId')?.trim() || undefined,
    limit: sp.get('limit') ?? undefined,
  });
  if (!parsedQuery.success) {
    return applyCorsHeaders(
      req,
      NextResponse.json(
        { error: { code: 'VALIDATION_ERROR', message: 'Invalid seedTrackId or limit parameter' } },
        { status: 422 },
      ),
    );
  }
  const { seedTrackId, limit } = parsedQuery.data;
  const similar = await service.get_similar_tracks(seedTrackId, limit);
  return applyCorsHeaders(req, NextResponse.json({ seedTrackId, count: similar.length, tracks: similar }));
}

export async function POST(req: NextRequest) {
  let body: unknown;
  try {
    body = await req.json();
  } catch {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'INVALID_JSON', message: 'Malformed request body' } }, { status: 400 }),
    );
  }

  const parsed = QueueSeedRequestSchema.safeParse(body);
  if (!parsed.success) {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'VALIDATION_ERROR', message: 'Invalid queue seed payload' } }, { status: 422 }),
    );
  }

  const service = getRollingQueueService();
  const res = await service.seedSession(parsed.data);
  return applyCorsHeaders(req, NextResponse.json(res, { status: 201 }));
}
