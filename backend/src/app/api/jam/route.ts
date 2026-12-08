import { NextRequest, NextResponse } from 'next/server';
import { applyCorsHeaders, corsPreflight } from '@/lib/cors';
import { CreateJamSchema, getJamService } from '@/lib/jam/jamService';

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

  const parsed = CreateJamSchema.safeParse(body);
  if (!parsed.success) {
    return applyCorsHeaders(
      req,
      NextResponse.json(
        { error: { code: 'VALIDATION_ERROR', message: 'Invalid jam session payload' } },
        { status: 422 },
      ),
    );
  }

  const created = await getJamService().createSession(parsed.data);
  return applyCorsHeaders(
    req,
    NextResponse.json(
      {
        code: created.code,
        hostSecret: created.hostSecret,
        sharePath: `/jam/${created.code}`,
        session: created.session,
      },
      { status: 201 },
    ),
  );
}
