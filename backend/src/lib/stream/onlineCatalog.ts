import { getSearchService } from '@/lib/search/searchService';
import type { CloudTrack } from '@/lib/types';

function cleanArtwork(raw: string | undefined, videoId?: string): string {
  const url = (raw ?? '').trim();
  if (url.startsWith('http://')) {
    return `https://${url.slice('http://'.length)}`;
  }
  if (url.startsWith('https://')) {
    return url;
  }
  if (videoId) {
    return `https://i.ytimg.com/vi/${videoId}/hqdefault.jpg`;
  }
  return '';
}

function inferMoodTags(text: string): string[] {
  const lower = text.toLowerCase();
  const tags = new Set<string>(['for-you']);
  if (/lofi|lo-fi|chill|acoustic|rain/.test(lower)) tags.add('chill');
  if (/focus|study|piano|ambient|coding/.test(lower)) tags.add('focus');
  if (/night|midnight|synth|r&b|drive/.test(lower)) tags.add('late-night');
  if (/workout|gym|dance|edm|party|rap/.test(lower)) tags.add('workout');
  if (/indie|alt|folk/.test(lower)) tags.add('indie');
  if (/jazz|blues|soul/.test(lower)) tags.add('jazz');
  return Array.from(tags);
}

function parseDurationText(raw: string): number {
  const parts = raw
    .trim()
    .split(':')
    .map((p) => Number(p))
    .filter((n) => Number.isFinite(n));
  if (parts.length === 2) return parts[0]! * 60 + parts[1]!;
  if (parts.length === 3) return parts[0]! * 3600 + parts[1]! * 60 + parts[2]!;
  return 200;
}

async function fetchJsonWithTimeout<T>(url: string, init?: RequestInit, timeoutMs = 4000): Promise<T | null> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const res = await fetch(url, { ...init, signal: controller.signal, cache: 'no-store' });
    if (!res.ok) return null;
    return (await res.json()) as T;
  } catch {
    return null;
  } finally {
    clearTimeout(timer);
  }
}

async function searchYoutubeMusicWeb(query: string, limit = 12): Promise<CloudTrack[]> {
  interface YtRuns {
    runs?: Array<{ text?: string; navigationEndpoint?: { watchEndpoint?: { videoId?: string } } }>;
  }
  interface YtRenderer {
    flexColumns?: Array<{ musicResponsiveListItemFlexColumnRenderer?: { text?: YtRuns } }>;
    playlistItemData?: { videoId?: string };
    overlay?: {
      musicItemThumbnailOverlayRenderer?: {
        content?: { musicPlayButtonRenderer?: { playNavigationEndpoint?: { watchEndpoint?: { videoId?: string } } } };
      };
    };
    thumbnail?: { musicThumbnailRenderer?: { thumbnail?: { thumbnails?: Array<{ url?: string }> } } };
  }

  const data = await fetchJsonWithTimeout<Record<string, unknown>>(
    'https://music.youtube.com/youtubei/v1/search?prettyPrint=false',
    {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
        Origin: 'https://music.youtube.com',
        Referer: 'https://music.youtube.com/',
      },
      body: JSON.stringify({
        context: {
          client: {
            clientName: 'WEB_REMIX',
            clientVersion: '1.20241120.01.00',
            hl: 'en',
            gl: 'US',
          },
        },
        query,
        params: 'EgWKAQIIAWoMEAMQBBAJEAoQBRAV',
      }),
    },
    4500,
  );
  if (!data) return [];

  const out: CloudTrack[] = [];
  const walk = (node: unknown) => {
    if (!node || typeof node !== 'object' || out.length >= limit) return;
    if (Array.isArray(node)) {
      for (const item of node) walk(item);
      return;
    }
    const obj = node as Record<string, unknown>;
    const renderer = obj.musicResponsiveListItemRenderer as YtRenderer | undefined;
    if (renderer) {
      const cols = renderer.flexColumns ?? [];
      const col0Runs = cols[0]?.musicResponsiveListItemFlexColumnRenderer?.text?.runs ?? [];
      const col1Runs = cols[1]?.musicResponsiveListItemFlexColumnRenderer?.text?.runs ?? [];
      const videoId =
        renderer.playlistItemData?.videoId ??
        col0Runs.find((r) => r.navigationEndpoint?.watchEndpoint?.videoId)?.navigationEndpoint?.watchEndpoint?.videoId ??
        renderer.overlay?.musicItemThumbnailOverlayRenderer?.content?.musicPlayButtonRenderer?.playNavigationEndpoint
          ?.watchEndpoint?.videoId;

      const title = col0Runs.map((r) => r.text ?? '').join('').trim();
      const subtitleParts = col1Runs
        .map((r) => (r.text ?? '').trim())
        .filter((t) => t && t !== '•' && t !== 'Song' && t !== 'Video');
      const durationRaw = subtitleParts.find((p) => /^\d{1,2}:\d{2}(:\d{2})?$/.test(p));
      const artist = subtitleParts.filter((p) => p !== durationRaw).slice(0, 2).join(', ') || 'YouTube Music';
      const thumbs = renderer.thumbnail?.musicThumbnailRenderer?.thumbnail?.thumbnails ?? [];
      const art = thumbs[thumbs.length - 1]?.url;

      if (videoId && title) {
        out.push({
          id: `yt-${videoId}`,
          title,
          artist,
          album: 'YouTube Music',
          artworkUrl: cleanArtwork(art, videoId),
          audioUrl: null,
          youtubeVideoId: videoId,
          streamType: 'youtube',
          durationSec: durationRaw ? parseDurationText(durationRaw) : 200,
          genres: ['YouTube Music'],
          moods: inferMoodTags(`${title} ${artist}`),
          source: 'youtube',
          externalUrl: `https://music.youtube.com/watch?v=${videoId}`,
          popularity: 85,
        });
      }
      return;
    }
    for (const val of Object.values(obj)) {
      walk(val);
    }
  };
  walk(data);
  return out;
}

async function searchAudius(query: string, limit = 10): Promise<CloudTrack[]> {
  interface AudiusTrack {
    id?: string;
    title?: string;
    duration?: number;
    genre?: string;
    mood?: string;
    play_count?: number;
    permalink?: string;
    artwork?: { '480x480'?: string; '1000x1000'?: string; '150x150'?: string };
    user?: { name?: string };
  }
  const encoded = encodeURIComponent(query);
  const endpoints = [
    `https://discoveryprovider.audius.co/v1/tracks/search?query=${encoded}&app_name=RiVibe`,
    `https://discoveryprovider2.audius.co/v1/tracks/search?query=${encoded}&app_name=RiVibe`,
  ];
  for (const endpoint of endpoints) {
    const json = await fetchJsonWithTimeout<{ data?: AudiusTrack[] }>(endpoint, undefined, 3500);
    const rows = json?.data;
    if (!rows || rows.length === 0) continue;
    return rows
      .filter((r) => r.id && r.title)
      .slice(0, limit)
      .map((r) => {
        const art = r.artwork?.['480x480'] ?? r.artwork?.['1000x1000'] ?? r.artwork?.['150x150'];
        const title = r.title!.trim();
        const artist = r.user?.name?.trim() || 'Independent Artist';
        return {
          id: `aud-${r.id}`,
          title,
          artist,
          album: r.genre ? `${r.genre} · Audius` : 'Audius Stream',
          artworkUrl: cleanArtwork(art),
          audioUrl: `https://discoveryprovider.audius.co/v1/tracks/${encodeURIComponent(r.id!)}/stream?app_name=RiVibe`,
          streamType: 'full' as const,
          durationSec: Math.max(30, Math.round(r.duration ?? 180)),
          genres: r.genre ? [r.genre] : ['Electronic'],
          moods: inferMoodTags(`${title} ${r.genre ?? ''} ${r.mood ?? ''}`),
          source: 'audius',
          externalUrl: r.permalink ? `https://audius.co${r.permalink}` : undefined,
          popularity: Math.min(95, 55 + Math.round(Math.log10(Math.max(10, r.play_count ?? 100)) * 8)),
        };
      });
  }
  return [];
}

async function searchItunes(query: string, limit = 10): Promise<CloudTrack[]> {
  interface ItunesRow {
    trackId?: number;
    trackName?: string;
    artistName?: string;
    collectionName?: string;
    artworkUrl100?: string;
    previewUrl?: string;
    trackTimeMillis?: number;
    primaryGenreName?: string;
    trackViewUrl?: string;
  }
  const url = `https://itunes.apple.com/search?term=${encodeURIComponent(query)}&media=music&entity=song&limit=${limit}`;
  const json = await fetchJsonWithTimeout<{ results?: ItunesRow[] }>(url, undefined, 3200);
  const rows = json?.results ?? [];
  return rows
    .filter((r) => r.trackId && r.trackName && r.previewUrl)
    .map((r) => {
      const hiArt = (r.artworkUrl100 ?? '').replace('100x100bb', '600x600bb');
      const title = r.trackName!.trim();
      const artist = r.artistName?.trim() || 'Unknown Artist';
      return {
        id: `itu-${r.trackId}`,
        title,
        artist,
        album: r.collectionName?.trim() || 'Single',
        artworkUrl: cleanArtwork(hiArt),
        audioUrl: r.previewUrl!,
        streamType: 'preview' as const,
        durationSec: Math.max(30, Math.round((r.trackTimeMillis ?? 180_000) / 1000)),
        genres: r.primaryGenreName ? [r.primaryGenreName] : ['Pop'],
        moods: inferMoodTags(`${title} ${r.primaryGenreName ?? ''}`),
        source: 'itunes',
        externalUrl: r.trackViewUrl,
        popularity: 76,
      };
    });
}

function dedupeTracks(tracks: CloudTrack[]): CloudTrack[] {
  const seenIds = new Set<string>();
  const seenKeys = new Set<string>();
  const out: CloudTrack[] = [];
  for (const t of tracks) {
    if (seenIds.has(t.id)) continue;
    const key = `${t.title.toLowerCase().replace(/[^a-z0-9]/g, '')}:${t.artist.toLowerCase().split(',')[0]?.replace(/[^a-z0-9]/g, '') ?? ''}`;
    if (key.length > 3 && seenKeys.has(key)) continue;
    seenIds.add(t.id);
    if (key.length > 3) seenKeys.add(key);
    out.push(t);
  }
  return out;
}

export async function searchOnlineCatalog(query: string, limit = 24): Promise<CloudTrack[]> {
  const clean = query.trim();
  if (!clean) return fetchHomeBrowseCatalog();

  const service = getSearchService();
  const localHybrid = await service.hybridSearch({ q: clean, mode: 'hybrid', limit: 8 });
  const localTracks: CloudTrack[] = localHybrid.categories.songs
    .filter((hit) => hit.scores.bm25Score > 0 || hit.scores.vectorSimilarity >= 0.72)
    .map((hit) => ({
      id: hit.track.id,
      title: hit.track.title,
      artist: hit.track.artist,
      album: hit.track.album,
      artworkUrl: hit.track.artworkUrl,
      audioUrl: null,
      youtubeVideoId: hit.track.youtubeVideoId,
      streamType: hit.track.streamType,
      durationSec: hit.track.durationSec,
      genres: hit.track.genres,
      moods: hit.track.moods,
      releaseYear: hit.track.releaseYear,
      source: 'catalog',
      popularity: hit.track.popularity,
    }));

  const [ytTracks, audiusTracks, itunesTracks] = await Promise.all([
    searchYoutubeMusicWeb(clean, 14),
    searchAudius(clean, 8),
    searchItunes(clean, 8),
  ]);

  return dedupeTracks([...ytTracks, ...audiusTracks, ...localTracks, ...itunesTracks]).slice(0, limit);
}

export async function fetchHomeBrowseCatalog(): Promise<CloudTrack[]> {
  const service = getSearchService();
  const seededHybrid = await service.hybridSearch({
    vibe: 'chill driving late night pop',
    mode: 'vibe',
    limit: 16,
  });
  const seeded: CloudTrack[] = seededHybrid.categories.songs.map((hit) => ({
      id: hit.track.id,
      title: hit.track.title,
      artist: hit.track.artist,
      album: hit.track.album,
      artworkUrl: hit.track.artworkUrl,
      audioUrl: null,
      youtubeVideoId: hit.track.youtubeVideoId,
      streamType: hit.track.streamType,
      durationSec: hit.track.durationSec,
      genres: hit.track.genres,
      moods: hit.track.moods,
      releaseYear: hit.track.releaseYear,
      source: 'catalog',
      popularity: hit.track.popularity,
    }));

  interface AudiusTrendingRow {
    id?: string;
    title?: string;
    duration?: number;
    genre?: string;
    artwork?: { '480x480'?: string };
    user?: { name?: string };
  }
  const trendingJson = await fetchJsonWithTimeout<{ data?: AudiusTrendingRow[] }>(
    'https://discoveryprovider.audius.co/v1/tracks/trending?time=week&limit=10&app_name=RiVibe',
    undefined,
    3000,
  );
  const trending: CloudTrack[] = (trendingJson?.data ?? [])
    .filter((r) => r.id && r.title)
    .map((r) => ({
      id: `aud-${r.id}`,
      title: r.title!.trim(),
      artist: r.user?.name?.trim() || 'Trending Artist',
      album: r.genre ? `${r.genre} · Trending` : 'Audius Trending',
      artworkUrl: cleanArtwork(r.artwork?.['480x480']),
      audioUrl: `https://discoveryprovider.audius.co/v1/tracks/${encodeURIComponent(r.id!)}/stream?app_name=RiVibe`,
      streamType: 'full' as const,
      durationSec: Math.max(30, Math.round(r.duration ?? 180)),
      genres: r.genre ? [r.genre] : ['Trending'],
      moods: inferMoodTags(`${r.title ?? ''} ${r.genre ?? ''}`),
      source: 'audius',
      popularity: 88,
    }));

  return dedupeTracks([...seeded, ...trending]).slice(0, 24);
}

export interface WatchRadioEndpoint {
  videoId?: string;
  playlistId?: string;
  params?: string;
}

export interface YoutubeRadioResult {
  tracks: CloudTrack[];
  relatedTracks: CloudTrack[];
  continuation: string | null;
  endpoint: WatchRadioEndpoint;
  source: 'youtube_music_next' | 'catalog_fallback';
}

interface YtRunItem {
  text?: string;
  navigationEndpoint?: {
    browseEndpoint?: {
      browseId?: string;
      browseEndpointContextSupportedConfigs?: {
        browseEndpointContextMusicConfig?: { pageType?: string };
      };
    };
    watchEndpoint?: { videoId?: string; playlistId?: string; params?: string };
  };
}

function parsePanelVideoRenderer(panel: Record<string, unknown>): CloudTrack | null {
  const videoId = typeof panel.videoId === 'string' ? panel.videoId.trim() : '';
  if (!videoId) return null;

  const titleRuns = ((panel.title as { runs?: YtRunItem[] } | undefined)?.runs ?? []);
  const title = titleRuns.map((r) => r.text ?? '').join('').trim();
  if (!title) return null;

  const bylineRuns =
    ((panel.longBylineText as { runs?: YtRunItem[] } | undefined)?.runs ??
      (panel.shortBylineText as { runs?: YtRunItem[] } | undefined)?.runs ??
      []);

  const artistParts: string[] = [];
  let album = '';
  for (const run of bylineRuns) {
    const text = (run.text ?? '').trim();
    if (!text || text === '•' || text === '·' || text === ',' || text === '&') continue;
    const pageType =
      run.navigationEndpoint?.browseEndpoint?.browseEndpointContextSupportedConfigs
        ?.browseEndpointContextMusicConfig?.pageType ?? '';
    if (pageType === 'MUSIC_PAGE_TYPE_ALBUM') {
      album = text;
      continue;
    }
    if (
      /^\d{4}$/.test(text) ||
      /^\d{1,2}:\d{2}(:\d{2})?$/.test(text) ||
      /views|plays|song|video/i.test(text)
    ) {
      continue;
    }
    if (artistParts.length < 3) {
      artistParts.push(text);
    }
  }
  const artist = artistParts.join(', ') || 'YouTube Music';

  const lengthRuns = ((panel.lengthText as { runs?: YtRunItem[] } | undefined)?.runs ?? []);
  const lengthRaw =
    lengthRuns.map((r) => r.text ?? '').join('').trim() ||
    ((panel.lengthText as { simpleText?: string } | undefined)?.simpleText ?? '');
  const durationSec = lengthRaw ? parseDurationText(lengthRaw) : 200;

  const thumbs =
    ((panel.thumbnail as { thumbnails?: Array<{ url?: string }> } | undefined)?.thumbnails ?? []);
  const art = thumbs[thumbs.length - 1]?.url;

  return {
    id: `yt-${videoId}`,
    title,
    artist,
    album: album || 'Up Next Radio',
    artworkUrl: cleanArtwork(art, videoId),
    audioUrl: null,
    youtubeVideoId: videoId,
    streamType: 'youtube',
    durationSec,
    genres: ['YouTube Music'],
    moods: inferMoodTags(`${title} ${artist}`),
    source: 'youtube',
    externalUrl: `https://music.youtube.com/watch?v=${videoId}`,
    popularity: 85,
  };
}

function extractContinuationToken(panel: Record<string, unknown> | undefined): string | null {
  if (!panel) return null;
  const continuations = panel.continuations as Array<Record<string, unknown>> | undefined;
  if (!Array.isArray(continuations)) return null;
  for (const c of continuations) {
    const nextToken = (c.nextContinuationData as { continuation?: string } | undefined)?.continuation?.trim();
    if (nextToken) return nextToken;
    const radioToken = (c.nextRadioContinuationData as { continuation?: string } | undefined)?.continuation?.trim();
    if (radioToken) return radioToken;
  }
  return null;
}

export function parseYoutubeMusicNextPayload(
  root: Record<string, unknown>,
  fallbackEndpoint: WatchRadioEndpoint = {},
): {
  tracks: CloudTrack[];
  continuation: string | null;
  automixEndpoint: WatchRadioEndpoint | null;
  relatedBrowseId: string | null;
} {
  const contPanel = (root.continuationContents as { playlistPanelContinuation?: Record<string, unknown> } | undefined)
    ?.playlistPanelContinuation;

  const singleCol = (
    root.contents as { singleColumnMusicWatchNextResultsRenderer?: Record<string, unknown> } | undefined
  )?.singleColumnMusicWatchNextResultsRenderer;
  const tabs =
    ((
      (singleCol?.tabbedRenderer as { watchNextTabbedResultsRenderer?: { tabs?: Array<Record<string, unknown>> } })
        ?.watchNextTabbedResultsRenderer?.tabs
    ) ?? []);

  let relatedBrowseId: string | null = null;
  tabs.forEach((tabObj, idx) => {
    const tr = tabObj.tabRenderer as
      | { endpoint?: { browseEndpoint?: { browseId?: string } } }
      | undefined;
    const bid = tr?.endpoint?.browseEndpoint?.browseId?.trim() ?? '';
    if (bid && (bid.startsWith('MPTRt_') || idx === 2)) {
      relatedBrowseId = bid;
    }
  });

  const firstTabPanel = (
    (
      tabs[0]?.tabRenderer as {
        content?: { musicQueueRenderer?: { content?: { playlistPanelRenderer?: Record<string, unknown> } } };
      } | undefined
    )?.content?.musicQueueRenderer?.content?.playlistPanelRenderer
  );

  const panel = contPanel ?? firstTabPanel;
  const contents = (panel?.contents as Array<Record<string, unknown>> | undefined) ?? [];

  const tracks: CloudTrack[] = [];
  const seenVid = new Set<string>();
  let automixEndpoint: WatchRadioEndpoint | null = null;

  for (let i = 0; i < contents.length; i++) {
    const entry = contents[i]!;
    const panelVideo = entry.playlistPanelVideoRenderer as Record<string, unknown> | undefined;
    if (panelVideo) {
      const track = parsePanelVideoRenderer(panelVideo);
      if (track?.youtubeVideoId && !seenVid.has(track.youtubeVideoId)) {
        seenVid.add(track.youtubeVideoId);
        tracks.push(track);
      }
      continue;
    }

    const automix = (
      entry.automixPreviewVideoRenderer as {
        content?: {
          automixPlaylistVideoRenderer?: {
            navigationEndpoint?: { watchPlaylistEndpoint?: { playlistId?: string; params?: string } };
          };
        };
      } | undefined
    )?.content?.automixPlaylistVideoRenderer?.navigationEndpoint?.watchPlaylistEndpoint;
    if (automix?.playlistId?.trim()) {
      automixEndpoint = {
        videoId: fallbackEndpoint.videoId,
        playlistId: automix.playlistId.trim(),
        params: automix.params?.trim() || undefined,
      };
    }
  }

  return {
    tracks,
    continuation: extractContinuationToken(panel),
    automixEndpoint,
    relatedBrowseId,
  };
}

function collectBrowseRelatedTracks(root: unknown, seenVid: Set<string>, limit: number): CloudTrack[] {
  const out: CloudTrack[] = [];
  const walk = (node: unknown) => {
    if (!node || typeof node !== 'object' || out.length >= limit) return;
    if (Array.isArray(node)) {
      for (const item of node) walk(item);
      return;
    }
    const obj = node as Record<string, unknown>;
    const panel = obj.playlistPanelVideoRenderer as Record<string, unknown> | undefined;
    if (panel) {
      const t = parsePanelVideoRenderer(panel);
      if (t?.youtubeVideoId && !seenVid.has(t.youtubeVideoId)) {
        seenVid.add(t.youtubeVideoId);
        out.push(t);
      }
      return;
    }
    const responsive = obj.musicResponsiveListItemRenderer as Record<string, unknown> | undefined;
    if (responsive) {
      const cols = (responsive.flexColumns as Array<{ musicResponsiveListItemFlexColumnRenderer?: { text?: { runs?: YtRunItem[] } } }> | undefined) ?? [];
      const col0 = cols[0]?.musicResponsiveListItemFlexColumnRenderer?.text?.runs ?? [];
      const col1 = cols[1]?.musicResponsiveListItemFlexColumnRenderer?.text?.runs ?? [];
      const vid =
        (responsive.playlistItemData as { videoId?: string } | undefined)?.videoId ??
        col0.find((r) => r.navigationEndpoint?.watchEndpoint?.videoId)?.navigationEndpoint?.watchEndpoint?.videoId;
      const title = col0.map((r) => r.text ?? '').join('').trim();
      const artist =
        col1
          .map((r) => (r.text ?? '').trim())
          .filter((t) => t && t !== '•' && t !== 'Song' && t !== 'Video')
          .slice(0, 2)
          .join(', ') || 'YouTube Music';
      const thumbs = ((responsive.thumbnail as { musicThumbnailRenderer?: { thumbnail?: { thumbnails?: Array<{ url?: string }> } } } | undefined)
        ?.musicThumbnailRenderer?.thumbnail?.thumbnails ?? []);
      if (vid && title && !seenVid.has(vid)) {
        seenVid.add(vid);
        out.push({
          id: `yt-${vid}`,
          title,
          artist,
          album: 'Related',
          artworkUrl: cleanArtwork(thumbs[thumbs.length - 1]?.url, vid),
          audioUrl: null,
          youtubeVideoId: vid,
          streamType: 'youtube',
          durationSec: 200,
          genres: ['YouTube Music'],
          moods: inferMoodTags(`${title} ${artist}`),
          source: 'youtube',
          externalUrl: `https://music.youtube.com/watch?v=${vid}`,
          popularity: 82,
        });
      }
      return;
    }
    for (const v of Object.values(obj)) {
      walk(v);
    }
  };
  walk(root);
  return out;
}

async function postYoutubeMusicWeb(endpoint: 'next' | 'browse', body: Record<string, unknown>) {
  return fetchJsonWithTimeout<Record<string, unknown>>(
    `https://music.youtube.com/youtubei/v1/${endpoint}?prettyPrint=false`,
    {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
        Origin: 'https://music.youtube.com',
        Referer: 'https://music.youtube.com/',
      },
      body: JSON.stringify({
        context: {
          client: {
            clientName: 'WEB_REMIX',
            clientVersion: '1.20241120.01.00',
            hl: 'en',
            gl: 'US',
          },
        },
        ...body,
      }),
    },
    4500,
  );
}

/**
 * Mobile-parity YouTube Music Up Next (`next` + `RDAMVM` Automix + continuation + Related)
 * for any YouTube Music track, falling back cleanly to similarity/artist search when unavailable.
 */
export async function fetchYoutubeMusicRadio(input: {
  videoId?: string | null;
  playlistId?: string | null;
  params?: string | null;
  continuation?: string | null;
  title?: string;
  artist?: string;
  excludeVideoIds?: string[];
  includeRelated?: boolean;
  limit?: number;
}): Promise<YoutubeRadioResult> {
  const cleanVid = input.videoId?.replace(/^yt-/, '').trim() || '';
  const limit = Math.max(8, Math.min(50, input.limit ?? 30));
  const excludeSet = new Set<string>(
    [cleanVid, ...(input.excludeVideoIds ?? [])].map((v) => v.replace(/^yt-/, '').trim()).filter(Boolean),
  );

  if (cleanVid || input.playlistId || input.continuation) {
    const reqBody: Record<string, unknown> = {
      isAudioOnly: true,
      enablePersistentPlaylistPanel: true,
      tunerSettingValue: 'AUTOMIX_SETTING_NORMAL',
    };
    if (cleanVid) reqBody.videoId = cleanVid;
    if (input.playlistId?.trim()) reqBody.playlistId = input.playlistId.trim();
    if (input.params?.trim()) reqBody.params = input.params.trim();
    if (input.continuation?.trim()) reqBody.continuation = input.continuation.trim();

    const firstJson = await postYoutubeMusicWeb('next', reqBody);
    if (firstJson) {
      let parsed = parseYoutubeMusicNextPayload(firstJson, {
        videoId: cleanVid || undefined,
        playlistId: input.playlistId?.trim() || undefined,
        params: input.params?.trim() || undefined,
      });

      let mergedTracks = [...parsed.tracks];
      let nextEndpoint: WatchRadioEndpoint = {
        videoId: cleanVid || undefined,
        playlistId: input.playlistId?.trim() || undefined,
        params: input.params?.trim() || undefined,
      };
      let nextContinuation = parsed.continuation;
      const relatedBrowseId = parsed.relatedBrowseId;

      if (!input.continuation && parsed.automixEndpoint?.playlistId) {
        const mixJson = await postYoutubeMusicWeb('next', {
          isAudioOnly: true,
          enablePersistentPlaylistPanel: true,
          tunerSettingValue: 'AUTOMIX_SETTING_NORMAL',
          videoId: cleanVid || undefined,
          playlistId: parsed.automixEndpoint.playlistId,
          params: parsed.automixEndpoint.params,
        });
        if (mixJson) {
          const mixParsed = parseYoutubeMusicNextPayload(mixJson, parsed.automixEndpoint);
          mergedTracks = dedupeTracks([...mergedTracks, ...mixParsed.tracks]);
          nextEndpoint = parsed.automixEndpoint;
          nextContinuation = mixParsed.continuation ?? nextContinuation;
        }
      }

      let relatedTracks: CloudTrack[] = [];
      if (input.includeRelated && relatedBrowseId) {
        const browseJson = await postYoutubeMusicWeb('browse', { browseId: relatedBrowseId });
        if (browseJson) {
          relatedTracks = collectBrowseRelatedTracks(browseJson, new Set(excludeSet), 20);
        }
      }

      const filteredTracks = mergedTracks
        .filter((t) => !t.youtubeVideoId || !excludeSet.has(t.youtubeVideoId))
        .slice(0, limit);

      if (filteredTracks.length > 0) {
        return {
          tracks: filteredTracks,
          relatedTracks,
          continuation: nextContinuation,
          endpoint: nextEndpoint,
          source: 'youtube_music_next',
        };
      }
    }
  }

  // Fallback for Audius/iTunes tracks or offline edge cases: query similar artist/title online + local catalog
  const fallbackQuery = `${input.artist ?? ''} ${input.title ?? ''}`.trim() || 'trending music';
  const searched = await searchOnlineCatalog(fallbackQuery, limit);
  const filtered = searched
    .filter((t) => !t.youtubeVideoId || !excludeSet.has(t.youtubeVideoId))
    .slice(0, limit);

  return {
    tracks: filtered,
    relatedTracks: filtered.slice(0, 12),
    continuation: null,
    endpoint: cleanVid ? { videoId: cleanVid } : {},
    source: 'catalog_fallback',
  };
}
