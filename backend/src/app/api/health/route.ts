import { NextRequest, NextResponse } from 'next/server';
import { isJwtSecretConfigured } from '@/lib/auth';
import { applyCorsHeaders, corsPreflight } from '@/lib/cors';
import { getAppDb } from '@/lib/db';

export async function OPTIONS(req: NextRequest) {
  return corsPreflight(req);
}

export async function GET(req: NextRequest) {
  try {
    const db = await getAppDb();
    await db.ping();
    return applyCorsHeaders(
      req,
      NextResponse.json({
        ok: true,
        service: 'rivibe-nextjs-backend',
        driver: db.driver,
        capabilities: {
          auth: true,
          librarySync: true,
          sqlite: true,
          turso: db.driver === 'turso',
          persistentDb: db.persistent,
          jwtConfigured: isJwtSecretConfigured(),
        },
      }),
    );
  } catch (err) {
    const message = err instanceof Error ? err.message : 'Database connection check failed';
    return applyCorsHeaders(
      req,
      NextResponse.json(
        {
          ok: false,
          service: 'rivibe-nextjs-backend',
          error: { code: 'DB_UNAVAILABLE', message },
        },
        { status: 503 },
      ),
    );
  }
}
