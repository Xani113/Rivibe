import { NextRequest, NextResponse } from 'next/server';
import { applyCorsHeaders, corsPreflight } from '@/lib/cors';
import { getAppDb } from '@/lib/db';

export async function OPTIONS(req: NextRequest) {
  return corsPreflight(req);
}

export async function GET(req: NextRequest) {
  getAppDb();
  return applyCorsHeaders(
    req,
    NextResponse.json({
      ok: true,
      service: 'rivibe-nextjs-backend',
      capabilities: {
        auth: true,
        librarySync: true,
        sqlite: true,
      },
    }),
  );
}
