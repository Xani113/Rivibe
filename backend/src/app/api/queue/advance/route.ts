import { NextRequest, NextResponse } from 'next/server';
import { applyCorsHeaders, corsPreflight } from '@/lib/cors';
import { QueueAdvanceRequestSchema } from '@/lib/queue/schema';
import { getRollingQueueService } from '@/lib/queue/rollingQueueService';

export async function OPTIONS(req: NextRequest) {
  return corsPreflight(req);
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

  const parsed = QueueAdvanceRequestSchema.safeParse(body);
  if (!parsed.success) {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'VALIDATION_ERROR', message: 'Invalid queue advance payload' } }, { status: 422 }),
    );
  }

  const service = getRollingQueueService();
  const updated = await service.advanceQueue(parsed.data);
  if (!updated) {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'NOT_FOUND', message: 'Queue session not found' } }, { status: 404 }),
    );
  }
  return applyCorsHeaders(req, NextResponse.json(updated));
}
