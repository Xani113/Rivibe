import { NextRequest, NextResponse } from 'next/server';
import { applyCorsHeaders, corsPreflight } from '@/lib/cors';
import { HybridSearchRequestSchema } from '@/lib/search/schema';
import { getSearchService } from '@/lib/search/searchService';

export async function OPTIONS(req: NextRequest) {
  return corsPreflight(req);
}

async function handleHybrid(req: NextRequest, raw: Record<string, unknown>) {
  const parsed = HybridSearchRequestSchema.safeParse(raw);
  if (!parsed.success) {
    return applyCorsHeaders(
      req,
      NextResponse.json(
        { error: { code: 'VALIDATION_ERROR', message: 'Invalid hybrid search request parameters' } },
        { status: 422 },
      ),
    );
  }

  const service = getSearchService();
  const payload = await service.hybridSearch(parsed.data);
  return applyCorsHeaders(req, NextResponse.json(payload));
}

export async function GET(req: NextRequest) {
  const sp = req.nextUrl.searchParams;
  return await handleHybrid(req, {
    q: sp.get('q') ?? '',
    vibe: sp.get('vibe') ?? '',
    mode: sp.get('mode') ?? 'hybrid',
    limit: sp.get('limit') ?? '20',
  });
}

export async function POST(req: NextRequest) {
  let body: Record<string, unknown>;
  try {
    body = (await req.json()) as Record<string, unknown>;
  } catch {
    return applyCorsHeaders(
      req,
      NextResponse.json({ error: { code: 'INVALID_JSON', message: 'Malformed request body' } }, { status: 400 }),
    );
  }
  return await handleHybrid(req, body);
}
