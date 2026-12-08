import { NextRequest, NextResponse } from 'next/server';
import { isAllowedProxyAudioUrl } from '@/lib/stream/streamResolver';

export async function GET(req: NextRequest) {
  const rawUrl = req.nextUrl.searchParams.get('url')?.trim() ?? '';
  if (!rawUrl || !isAllowedProxyAudioUrl(rawUrl)) {
    return NextResponse.json(
      { error: { code: 'FORBIDDEN_TARGET', message: 'Disallowed or invalid stream URL' } },
      { status: 403 },
    );
  }

  const upstreamHeaders: Record<string, string> = {
    'User-Agent': 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15',
  };
  const rangeHeader = req.headers.get('range');
  if (rangeHeader) {
    upstreamHeaders.Range = rangeHeader;
  }

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 15_000);
  try {
    const upstream = await fetch(rawUrl, {
      headers: upstreamHeaders,
      redirect: 'follow',
      signal: controller.signal,
      cache: 'no-store',
    });

    if (upstream.url && !isAllowedProxyAudioUrl(upstream.url)) {
      return NextResponse.json(
        { error: { code: 'FORBIDDEN_REDIRECT', message: 'Redirect target is not allowlisted' } },
        { status: 403 },
      );
    }

    const resHeaders = new Headers();
    const passthroughHeaders = ['content-type', 'content-length', 'content-range', 'accept-ranges'];
    for (const h of passthroughHeaders) {
      const val = upstream.headers.get(h);
      if (val) resHeaders.set(h, val);
    }
    if (!resHeaders.has('accept-ranges')) {
      resHeaders.set('accept-ranges', 'bytes');
    }
    resHeaders.set('cache-control', 'no-store, no-cache, must-revalidate');

    return new NextResponse(upstream.body, {
      status: upstream.status,
      headers: resHeaders,
    });
  } catch {
    return NextResponse.json(
      { error: { code: 'UPSTREAM_ERROR', message: 'Failed to stream audio' } },
      { status: 502 },
    );
  } finally {
    clearTimeout(timer);
  }
}
