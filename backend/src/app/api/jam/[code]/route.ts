import { NextRequest, NextResponse } from 'next/server';
import { applyCorsHeaders, corsPreflight } from '@/lib/cors';
import { getJamService, JamContributeSchema, JamHostSyncSchema } from '@/lib/jam/jamService';

type RouteContext = { params: Promise<{ code: string }> };

function extractHostSecret(req: NextRequest, bodySecret?: string): string {
  return (req.headers.get('x-jam-secret') ?? bodySecret ?? '').trim();
}

export async function OPTIONS(req: NextRequest) {
  return corsPreflight(req);
}

export async function GET(req: NextRequest, context: RouteContext) {
  const { code } = await context.params;
  const session = await getJamService().getSession(code);
  if (!session) {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'NOT_FOUND', message: 'Jam session not found' } }, { status: 404 }),
    );
  }
  return applyCorsHeaders(req, NextResponse.json({ session }));
}

export async function POST(req: NextRequest, context: RouteContext) {
  const { code } = await context.params;
  let body: unknown;
  try {
    body = await req.json();
  } catch {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'INVALID_JSON', message: 'Malformed request body' } }, { status: 400 }),
    );
  }

  const parsed = JamContributeSchema.safeParse(body);
  if (!parsed.success) {
    return applyCorsHeaders(
      req,
      NextResponse.json(
        { error: { code: 'VALIDATION_ERROR', message: 'Invalid guest track payload' } },
        { status: 422 },
      ),
    );
  }

  const updated = await getJamService().contributeTrack(code, parsed.data);
  if (!updated) {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'NOT_FOUND', message: 'Jam session not found' } }, { status: 404 }),
    );
  }
  return applyCorsHeaders(req, NextResponse.json(updated, { status: 201 }));
}

export async function PATCH(req: NextRequest, context: RouteContext) {
  const { code } = await context.params;
  let body: unknown;
  try {
    body = await req.json();
  } catch {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'INVALID_JSON', message: 'Malformed request body' } }, { status: 400 }),
    );
  }

  const parsed = JamHostSyncSchema.safeParse(body);
  if (!parsed.success) {
    return applyCorsHeaders(
      req,
      NextResponse.json(
        { error: { code: 'VALIDATION_ERROR', message: 'Invalid host sync payload' } },
        { status: 422 },
      ),
    );
  }

  const secret = extractHostSecret(req, parsed.data.hostSecret);
  if (!secret) {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'UNAUTHORIZED', message: 'Missing host secret' } }, { status: 401 }),
    );
  }

  const res = await getJamService().syncHostState(code, secret, parsed.data);
  if (!res.ok) {
    return applyCorsHeaders(
      req,
      NextResponse.json(
        { error: { code: res.status === 403 ? 'FORBIDDEN' : 'NOT_FOUND', message: 'Cannot update jam session' } },
        { status: res.status },
      ),
    );
  }
  return applyCorsHeaders(req, NextResponse.json({ session: res.session }));
}

export async function DELETE(req: NextRequest, context: RouteContext) {
  const { code } = await context.params;
  const secret = extractHostSecret(req);
  if (!secret) {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'UNAUTHORIZED', message: 'Missing host secret' } }, { status: 401 }),
    );
  }

  const res = await getJamService().endSession(code, secret);
  if (!res.ok) {
    return applyCorsHeaders(
      req,
      NextResponse.json(
        { error: { code: res.status === 403 ? 'FORBIDDEN' : 'NOT_FOUND', message: 'Cannot end jam session' } },
        { status: res.status },
      ),
    );
  }
  return applyCorsHeaders(req, NextResponse.json({ ok: true }));
}
