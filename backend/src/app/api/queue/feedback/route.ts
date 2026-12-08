import { NextRequest, NextResponse } from 'next/server';
import { applyCorsHeaders, corsPreflight } from '@/lib/cors';
import { QueueFeedbackRequestSchema } from '@/lib/queue/schema';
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

  const parsed = QueueFeedbackRequestSchema.safeParse(body);
  if (!parsed.success) {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'VALIDATION_ERROR', message: 'Invalid playback feedback payload' } }, { status: 422 }),
    );
  }

  const service = getRollingQueueService();
  const result = await service.applyPlaybackFeedback(parsed.data);
  if (!result) {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'NOT_FOUND', message: 'Session or track not found' } }, { status: 404 }),
    );
  }
  return applyCorsHeaders(req, NextResponse.json(result));
}
