import { NextRequest, NextResponse } from 'next/server';
import { applyCorsHeaders, corsPreflight } from '@/lib/cors';
import { InstantSearchQuerySchema } from '@/lib/search/schema';
import { getSearchService } from '@/lib/search/searchService';

export async function OPTIONS(req: NextRequest) {
  return corsPreflight(req);
}

export async function GET(req: NextRequest) {
  const sp = req.nextUrl.searchParams;
  const parsed = InstantSearchQuerySchema.safeParse({
    q: sp.get('q') ?? '',
    limit: sp.get('limit') ?? '10',
  });

  if (!parsed.success) {
    return applyCorsHeaders(
      req,
      NextResponse.json(
        { error: { code: 'VALIDATION_ERROR', message: 'Invalid instant search query parameters' } },
        { status: 422 },
      ),
    );
  }

  const service = getSearchService();
  const payload = await service.instantSearch(parsed.data.q, parsed.data.limit);
  return applyCorsHeaders(req, NextResponse.json(payload));
}
