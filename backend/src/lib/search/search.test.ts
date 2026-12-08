import { describe, it, expect, beforeEach, afterEach } from 'vitest';
import { NextRequest } from 'next/server';
import { createDb, listIndexedTracks, loadInvertedTermsCount, type RiVibeDb } from '@/lib/db';
import { SearchEngineService } from './searchService';
import { GET as instantRouteGet } from '@/app/api/search/instant/route';
import { GET as semanticRouteGet, POST as semanticRoutePost } from '@/app/api/search/semantic/route';
import { POST as hybridRoutePost } from '@/app/api/search/hybrid/route';

describe('Semantic & Textual Music Search Engine', () => {
  let service: SearchEngineService;
  let db: RiVibeDb;

  beforeEach(async () => {
    db = await createDb(':memory:');
    service = new SearchEngineService(db);
    await service.ensureInitialized();
  });

  afterEach(() => {
    db.close();
  });

  it('hydrates SQLite seed catalog, inverted terms, and 16D track embeddings', async () => {
    const tracks = await listIndexedTracks(db);
    expect(tracks.length).toBeGreaterThanOrEqual(24);
    expect(tracks[0]?.vector).toHaveLength(16);
    expect(await loadInvertedTermsCount(db)).toBeGreaterThan(80);
  });

  it('simulates full user typo typing journey ("Bli" -> "Blinding Lites" -> "Blinding Lights")', async () => {
    const step1 = await service.instantSearch('Bli', 8);
    expect(step1.suggestions.some((s) => s.text === 'Blinding Lights')).toBe(true);
    expect(step1.categories.songs[0]?.track.title).toBe('Blinding Lights');

    const step2 = await service.instantSearch('Blinding Lit', 8);
    expect(step2.categories.songs[0]?.track.title).toBe('Blinding Lights');

    const step3 = await service.instantSearch('Blinding Lites', 8);
    expect(step3.correctedQuery).toBe('Blinding Lights');
    expect(step3.didYouMean).toBe('Blinding Lights');
    expect(step3.categories.topResult?.kind).toBe('track');
    expect(step3.categories.topResult?.title).toBe('Blinding Lights');
    expect(step3.categories.songs[0]?.track.artist).toContain('The Weeknd');
    expect(step3.categories.artists.some((a) => a.name === 'The Weeknd')).toBe(true);
    expect(step3.categories.playlists.length).toBeGreaterThan(0);
    expect(step3.timingMs).toBeLessThan(50);
  });

  it('serves /api/search/semantic with top 20 closest vibe track IDs in milliseconds', async () => {
    const res = await service.semanticSearch('lofi music for late night coding', {
      topK: 20,
      metric: 'cosine',
    });

    expect(res.topK).toBe(20);
    expect(res.trackIds).toHaveLength(20);
    expect(res.results).toHaveLength(20);
    expect(res.timingMs).toBeLessThan(50);

    // Top 5 semantic matches must strongly prioritize late-night coding lofi & focus tracks
    const topFiveIds = res.trackIds.slice(0, 5);
    expect(
      topFiveIds.some((id) =>
        ['trk-midnight-coding-lofi', 'trk-warm-tape-study', 'trk-coffee-breath-lofi', 'trk-rain-window-lofi'].includes(
          id,
        ),
      ),
    ).toBe(true);
    expect(res.results[0]!.cosineSimilarity).toBeGreaterThan(0.8);

    // Angular distance mode must order ascending by angularDistance
    const angularRes = await service.semanticSearch('lofi music for late night coding', {
      topK: 20,
      metric: 'angular',
    });
    expect(angularRes.results[0]!.angularDistance).toBeLessThanOrEqual(
      angularRes.results[1]!.angularDistance,
    );
  });

  it('blends BM25 + Annoy vector + collaborative filtering popularity in hybrid ranking', async () => {
    const workout = await service.hybridSearch({
      q: '',
      vibe: 'high energy gym workout rap anthem',
      mode: 'vibe',
      limit: 10,
    });
    expect(
      ['trk-lose-yourself', 'trk-till-i-collapse', 'trk-levitating', 'trk-blinding-lights'].includes(
        workout.categories.songs[0]!.track.id,
      ),
    ).toBe(true);
    expect(workout.categories.songs[0]!.scores.collaborativeScore).toBeGreaterThan(0.6);

    const dual = await service.hybridSearch({
      q: 'The Weeeknd',
      vibe: 'neon midnight drive',
      mode: 'hybrid',
      limit: 10,
    });
    expect(dual.correctedQuery).toBe('The Weeknd');
    expect(dual.categories.topResult?.title).toBe('The Weeknd');
    expect(dual.categories.songs.some((s) => s.track.id === 'trk-blinding-lights')).toBe(true);
  });

  it('handles Next.js search route controllers end-to-end', async () => {
    const reqInstant = new NextRequest('http://localhost:3001/api/search/instant?q=Blinding+Lites');
    const resInstant = await instantRouteGet(reqInstant);
    expect(resInstant.status).toBe(200);
    const jsonInstant = (await resInstant.json()) as {
      correctedQuery: string;
      categories: { topResult: { title: string } | null; songs: unknown[]; artists: unknown[]; playlists: unknown[] };
    };
    expect(jsonInstant.correctedQuery).toBe('Blinding Lights');
    expect(jsonInstant.categories.topResult?.title).toBe('Blinding Lights');
    expect(jsonInstant.categories.songs.length).toBeGreaterThan(0);
    expect(jsonInstant.categories.artists.length).toBeGreaterThan(0);
    expect(jsonInstant.categories.playlists.length).toBeGreaterThan(0);

    const reqSem = new NextRequest('http://localhost:3001/api/search/semantic', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ query: 'lofi music for late night coding', topK: 20, metric: 'cosine' }),
    });
    const resSem = await semanticRoutePost(reqSem);
    expect(resSem.status).toBe(200);
    const jsonSem = (await resSem.json()) as { trackIds: string[] };
    expect(jsonSem.trackIds).toHaveLength(20);

    const reqSemGet = new NextRequest(
      'http://localhost:3001/api/search/semantic?q=lofi+music+for+late+night+coding',
    );
    const resSemGet = await semanticRouteGet(reqSemGet);
    expect(resSemGet.status).toBe(200);

    const reqHybrid = new NextRequest('http://localhost:3001/api/search/hybrid', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ q: 'Blinding Lites', vibe: 'late night drive', mode: 'hybrid' }),
    });
    const resHybrid = await hybridRoutePost(reqHybrid);
    expect(resHybrid.status).toBe(200);
  });
});
