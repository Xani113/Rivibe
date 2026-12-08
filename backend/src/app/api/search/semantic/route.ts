import { NextRequest, NextResponse } from 'next/server';
import { applyCorsHeaders, corsPreflight } from '@/lib/cors';
import { SemanticSearchRequestSchema } from '@/lib/search/schema';
import { getSearchService } from '@/lib/search/searchService';

export async function OPTIONS(req: NextRequest) {
  return corsPreflight(req);
}

async function handleSemantic(
  req: NextRequest,
  raw: { query?: unknown; topK?: unknown; metric?: unknown; blendPopularity?: unknown },
) {
  const parsed = SemanticSearchRequestSchema.safeParse(raw);
  if (!parsed.success) {
    return applyCorsHeaders(
      req,
      NextResponse.json(
        { error: { code: 'VALIDATION_ERROR', message: 'Invalid semantic search query or parameters' } },
        { status: 422 },
      ),
    );
  }

  const service = getSearchService();
  const payload = await service.semanticSearch(parsed.data.query, {
    topK: parsed.data.topK,
    metric: parsed.data.metric,
    blendPopularity: parsed.data.blendPopularity,
  });
  return applyCorsHeaders(req, NextResponse.json(payload));
}

export async function GET(req: NextRequest) {
  const sp = req.nextUrl.searchParams;
  return await handleSemantic(req, {
    query: sp.get('q') ?? sp.get('query') ?? '',
    topK: sp.get('topK') ?? '20',
    metric: sp.get('metric') ?? 'cosine',
    blendPopularity: sp.get('blendPopularity') === 'true',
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
  return await handleSemantic(req, body);
}
