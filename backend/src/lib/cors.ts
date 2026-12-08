import { NextRequest, NextResponse } from 'next/server';

const DEFAULT_ALLOWED = [
  'http://localhost:3000',
  'http://localhost:3001',
  'http://127.0.0.1:3000',
  'http://127.0.0.1:3001',
];

function getAllowedOrigins(): Set<string> {
  const envList = (process.env.ALLOWED_ORIGINS ?? '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);

  const vercelOrigins = [
    process.env.VERCEL_URL ? `https://${process.env.VERCEL_URL.trim()}` : '',
    process.env.VERCEL_BRANCH_URL ? `https://${process.env.VERCEL_BRANCH_URL.trim()}` : '',
    process.env.VERCEL_PROJECT_PRODUCTION_URL
      ? `https://${process.env.VERCEL_PROJECT_PRODUCTION_URL.trim()}`
      : '',
  ].filter(Boolean);

  return new Set([...DEFAULT_ALLOWED, ...vercelOrigins, ...envList]);
}

export function applyCorsHeaders(req: NextRequest, res: NextResponse): NextResponse {
  const origin = req.headers.get('origin');
  const allowed = getAllowedOrigins();
  if (origin && allowed.has(origin)) {
    res.headers.set('Access-Control-Allow-Origin', origin);
    res.headers.set('Access-Control-Allow-Credentials', 'true');
    res.headers.set('Vary', 'Origin');
    res.headers.set(
      'Access-Control-Allow-Headers',
      'Content-Type, Authorization, x-jam-secret',
    );
    res.headers.set('Access-Control-Allow-Methods', 'GET, POST, PUT, PATCH, DELETE, OPTIONS');
  }
  return res;
}

export function corsPreflight(req: NextRequest): NextResponse {
  return applyCorsHeaders(req, new NextResponse(null, { status: 204 }));
}
