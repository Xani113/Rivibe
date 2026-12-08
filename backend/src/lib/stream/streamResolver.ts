import net from 'node:net';

export interface ResolvedPlaybackResult {
  mode: 'audio' | 'youtube_embed';
  streamUrl: string | null;
  videoId?: string;
  mimeType?: string;
  sourceType: 'direct' | 'innertube' | 'iframe_fallback';
}

interface CachedStreamEntry {
  url: string;
  mimeType: string;
  expiresAt: number;
}

const STREAM_URL_CACHE = new Map<string, CachedStreamEntry>();
const MAX_URL_CACHE_SIZE = 150;
const STREAM_TTL_MS = 20 * 60_000;

const ALLOWED_EXACT_OR_SUFFIX_HOSTS = [
  'googlevideo.com',
  'mzstatic.com',
  'audius.co',
  'thestratos.net',
  'creatornode.audius.co',
  'audius.org',
];

function isPrivateOrReservedIp(host: string): boolean {
  const clean = host.replace(/^\[|\]$/g, '').toLowerCase();
  if (
    clean === 'localhost' ||
    clean === '0.0.0.0' ||
    clean === '::1' ||
    clean.endsWith('.local') ||
    clean.endsWith('.internal')
  ) {
    return true;
  }
  const ipVer = net.isIP(clean);
  if (ipVer === 4) {
    const octets = clean.split('.').map(Number);
    const [a, b] = octets;
    if (
      a === 10 ||
      a === 127 ||
      a === 0 ||
      (a === 169 && b === 254) ||
      (a === 172 && b !== undefined && b >= 16 && b <= 31) ||
      (a === 192 && b === 168) ||
      (a === 100 && b !== undefined && b >= 64 && b <= 127)
    ) {
      return true;
    }
  } else if (ipVer === 6) {
    if (clean === '::' || clean === '::1' || clean.startsWith('fc') || clean.startsWith('fd') || clean.startsWith('fe80')) {
      return true;
    }
  }
  return false;
}

/**
 * Enforces HTTPS + trusted audio CDN domain allowlist and blocks private/loopback SSRF targets.
 */
export function isAllowedProxyAudioUrl(rawUrl: string): boolean {
  try {
    const parsed = new URL(rawUrl);
    if (parsed.protocol !== 'https:') return false;
    const host = parsed.hostname.toLowerCase();
    if (!host || isPrivateOrReservedIp(host)) return false;

    return ALLOWED_EXACT_OR_SUFFIX_HOSTS.some(
      (domain) => host === domain || host.endsWith(`.${domain}`),
    );
  } catch {
    return false;
  }
}

function cacheResolvedUrl(videoId: string, url: string, mimeType: string): void {
  if (STREAM_URL_CACHE.size >= MAX_URL_CACHE_SIZE) {
    const firstKey = STREAM_URL_CACHE.keys().next().value;
    if (firstKey) STREAM_URL_CACHE.delete(firstKey);
  }
  STREAM_URL_CACHE.set(videoId, { url, mimeType, expiresAt: Date.now() + STREAM_TTL_MS });
}

async function resolveYoutubeAudioViaInnertube(videoId: string): Promise<CachedStreamEntry | null> {
  const cleanVid = videoId.replace(/^yt-/, '').trim();
  if (!/^[A-Za-z0-9_-]{11}$/.test(cleanVid)) return null;

  const cached = STREAM_URL_CACHE.get(cleanVid);
  if (cached && cached.expiresAt > Date.now()) {
    return cached;
  }

  interface AdaptiveFormat {
    itag?: number;
    url?: string;
    mimeType?: string;
    bitrate?: number;
    audioQuality?: string;
  }
  interface PlayerResponse {
    playabilityStatus?: { status?: string };
    streamingData?: { adaptiveFormats?: AdaptiveFormat[] };
  }

  const clientConfigs = [
    {
      clientName: 'IOS',
      clientVersion: '19.29.1',
      deviceMake: 'Apple',
      deviceModel: 'iPhone16,2',
      userAgent: 'com.google.ios.youtube/19.29.1 (iPhone16,2; U; CPU iOS 17_5_1 like Mac OS X)',
    },
    {
      clientName: 'ANDROID',
      clientVersion: '19.29.37',
      androidSdkVersion: 34,
      userAgent: 'com.google.android.youtube/19.29.37 (Linux; U; Android 14)',
    },
  ];

  for (const cfg of clientConfigs) {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 3500);
    try {
      const res = await fetch('https://youtubei.googleapis.com/youtubei/v1/player?prettyPrint=false', {
        method: 'POST',
        signal: controller.signal,
        cache: 'no-store',
        headers: {
          'Content-Type': 'application/json',
          'User-Agent': cfg.userAgent,
        },
        body: JSON.stringify({
          videoId: cleanVid,
          context: {
            client: {
              clientName: cfg.clientName,
              clientVersion: cfg.clientVersion,
              deviceMake: cfg.deviceMake,
              deviceModel: cfg.deviceModel,
              androidSdkVersion: cfg.androidSdkVersion,
              hl: 'en',
              gl: 'US',
            },
          },
          playbackContext: { contentPlaybackContext: { html5Preference: 'HTML5_PREF_WANTS' } },
          contentCheckOk: true,
          racyCheckOk: true,
        }),
      });
      if (!res.ok) continue;
      const body = (await res.json()) as PlayerResponse;
      if (body.playabilityStatus?.status !== 'OK') continue;

      const formats = body.streamingData?.adaptiveFormats ?? [];
      const m4aAudio = formats
        .filter((f) => f.url && f.mimeType?.toLowerCase().includes('audio/mp4') && isAllowedProxyAudioUrl(f.url))
        .sort((a, b) => (b.bitrate ?? 0) - (a.bitrate ?? 0));
      const anyAudio = formats
        .filter((f) => f.url && f.mimeType?.toLowerCase().startsWith('audio/') && isAllowedProxyAudioUrl(f.url))
        .sort((a, b) => (b.bitrate ?? 0) - (a.bitrate ?? 0));

      const chosen = m4aAudio[0] ?? anyAudio[0];
      if (chosen?.url) {
        const mimeType = chosen.mimeType?.split(';')[0]?.trim() || 'audio/mp4';
        cacheResolvedUrl(cleanVid, chosen.url, mimeType);
        return { url: chosen.url, mimeType, expiresAt: Date.now() + STREAM_TTL_MS };
      }
    } catch {
      // Fall through cleanly to next client or YouTube iframe fallback
    } finally {
      clearTimeout(timer);
    }
  }
  return null;
}

export async function resolvePlayableStream(input: {
  videoId?: string | null;
  audioUrl?: string | null;
}): Promise<ResolvedPlaybackResult> {
  const cleanVid = input.videoId?.replace(/^yt-/, '').trim() || '';
  const cleanAudio = input.audioUrl?.trim() || '';

  if (cleanAudio && isAllowedProxyAudioUrl(cleanAudio)) {
    return {
      mode: 'audio',
      streamUrl: `/api/stream/proxy?url=${encodeURIComponent(cleanAudio)}`,
      videoId: cleanVid || undefined,
      mimeType: cleanAudio.includes('.m4a') ? 'audio/mp4' : 'audio/mpeg',
      sourceType: 'direct',
    };
  }

  if (cleanVid) {
    const resolved = await resolveYoutubeAudioViaInnertube(cleanVid);
    if (resolved) {
      return {
        mode: 'audio',
        streamUrl: `/api/stream/proxy?url=${encodeURIComponent(resolved.url)}`,
        videoId: cleanVid,
        mimeType: resolved.mimeType,
        sourceType: 'innertube',
      };
    }
    return {
      mode: 'youtube_embed',
      streamUrl: null,
      videoId: cleanVid,
      sourceType: 'iframe_fallback',
    };
  }

  return {
    mode: 'youtube_embed',
    streamUrl: null,
    sourceType: 'iframe_fallback',
  };
}
