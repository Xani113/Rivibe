import { AUDIO_VIBE_DIMENSIONS, type AudioAttributes, VECTOR_DIM } from './schema';

const DEFAULT_ATTRIBUTES: AudioAttributes = {
  tempo: 0.5,
  valence: 0.5,
  energy: 0.5,
  acousticness: 0.35,
  danceability: 0.5,
  instrumentalness: 0.2,
  speechiness: 0.12,
  liveness: 0.18,
  warmth: 0.5,
  nocturnal: 0.4,
  chill: 0.45,
  focus: 0.4,
  euphoric: 0.4,
  melancholy: 0.3,
  synthElectronic: 0.45,
  rhythmicGroove: 0.5,
};

/** Converts an AudioAttributes record to an L2-normalized 16D embedding vector. */
export function attributesToVector(attrs: AudioAttributes): number[] {
  const raw = AUDIO_VIBE_DIMENSIONS.map((dim) => {
    const val = attrs[dim];
    return Number.isFinite(val) ? Math.max(0, Math.min(1, val)) : 0;
  });
  return normalizeVector(raw);
}

/** L2-normalizes a vector; returns uniform unit vector if zero norm. */
export function normalizeVector(vec: number[]): number[] {
  let normSq = 0;
  for (let i = 0; i < vec.length; i++) {
    normSq += vec[i] * vec[i];
  }
  if (normSq <= 1e-12) {
    const uniform = 1 / Math.sqrt(Math.max(1, vec.length));
    return vec.map(() => uniform);
  }
  const invNorm = 1 / Math.sqrt(normSq);
  return vec.map((v) => v * invNorm);
}

/** Dot product between two equally-sized vectors (cosine similarity when unit-normalized). */
export function dotProduct(a: readonly number[], b: readonly number[]): number {
  const len = Math.min(a.length, b.length);
  let sum = 0;
  for (let i = 0; i < len; i++) {
    sum += a[i] * b[i];
  }
  return sum;
}

/** Cosine similarity clamped cleanly to [-1, 1]. */
export function cosineSimilarity(a: readonly number[], b: readonly number[]): number {
  let dot = 0;
  let normA = 0;
  let normB = 0;
  const len = Math.min(a.length, b.length);
  for (let i = 0; i < len; i++) {
    const av = a[i];
    const bv = b[i];
    dot += av * bv;
    normA += av * av;
    normB += bv * bv;
  }
  if (normA <= 1e-12 || normB <= 1e-12) return 0;
  const cos = dot / Math.sqrt(normA * normB);
  return Math.max(-1, Math.min(1, cos));
}

/**
 * Spotify Annoy angular distance: sqrt(2 * (1 - cos(u, v))) in [0, 2].
 * Directly monotonic with chord/cosine distance on the unit hypersphere.
 */
export function angularDistance(a: readonly number[], b: readonly number[]): number {
  const cos = cosineSimilarity(a, b);
  return Math.sqrt(Math.max(0, 2 * (1 - cos)));
}

const VIBE_LEXICON: Record<string, Partial<AudioAttributes>> = {
  lofi: { tempo: 0.28, energy: 0.22, warmth: 0.96, chill: 0.95, focus: 0.95, instrumentalness: 0.82, acousticness: 0.65, nocturnal: 0.78, speechiness: 0.04, danceability: 0.42 },
  'lo-fi': { tempo: 0.28, energy: 0.22, warmth: 0.96, chill: 0.95, focus: 0.95, instrumentalness: 0.82, acousticness: 0.65, nocturnal: 0.78, speechiness: 0.04, danceability: 0.42 },
  chillhop: { tempo: 0.34, energy: 0.28, warmth: 0.92, chill: 0.94, focus: 0.92, instrumentalness: 0.85, rhythmicGroove: 0.64 },
  coding: { tempo: 0.34, focus: 0.98, instrumentalness: 0.88, chill: 0.86, warmth: 0.78, nocturnal: 0.74, speechiness: 0.03, energy: 0.28 },
  study: { tempo: 0.3, focus: 0.98, instrumentalness: 0.9, chill: 0.88, speechiness: 0.02, energy: 0.22, warmth: 0.8 },
  reading: { tempo: 0.24, focus: 0.95, acousticness: 0.75, instrumentalness: 0.92, chill: 0.9, energy: 0.18 },
  late: { nocturnal: 0.94, chill: 0.76, warmth: 0.72, tempo: 0.36 },
  night: { nocturnal: 0.96, warmth: 0.7, chill: 0.7, synthElectronic: 0.58, melancholy: 0.45 },
  midnight: { nocturnal: 0.98, synthElectronic: 0.68, chill: 0.66, warmth: 0.68 },
  ambient: { tempo: 0.2, energy: 0.16, instrumentalness: 0.95, focus: 0.92, chill: 0.94, warmth: 0.8, acousticness: 0.55 },
  sleep: { tempo: 0.15, energy: 0.1, chill: 0.98, focus: 0.8, instrumentalness: 0.94, acousticness: 0.78, nocturnal: 0.92 },
  rain: { melancholy: 0.78, chill: 0.86, warmth: 0.82, acousticness: 0.75, nocturnal: 0.74, tempo: 0.28 },
  rainy: { melancholy: 0.78, chill: 0.86, warmth: 0.82, acousticness: 0.75, nocturnal: 0.74, tempo: 0.28 },
  coffee: { warmth: 0.92, chill: 0.88, acousticness: 0.74, focus: 0.8, tempo: 0.36, valence: 0.64 },
  jazz: { acousticness: 0.86, warmth: 0.88, instrumentalness: 0.78, rhythmicGroove: 0.68, chill: 0.72, focus: 0.74, liveness: 0.45 },
  piano: { acousticness: 0.94, instrumentalness: 0.92, warmth: 0.85, focus: 0.85, melancholy: 0.55, energy: 0.24 },
  acoustic: { acousticness: 0.95, warmth: 0.86, chill: 0.76, synthElectronic: 0.05, energy: 0.32 },
  sad: { valence: 0.12, melancholy: 0.96, energy: 0.24, tempo: 0.26, acousticness: 0.68, chill: 0.65 },
  heartbreak: { valence: 0.1, melancholy: 0.98, energy: 0.3, warmth: 0.72, acousticness: 0.65 },
  melancholy: { valence: 0.15, melancholy: 0.95, nocturnal: 0.75, chill: 0.7 },
  emotional: { melancholy: 0.82, warmth: 0.78, acousticness: 0.55, euphoric: 0.35 },
  romantic: { warmth: 0.88, valence: 0.58, chill: 0.68, acousticness: 0.55, nocturnal: 0.62, melancholy: 0.4 },
  workout: { tempo: 0.86, energy: 0.96, danceability: 0.84, euphoric: 0.88, rhythmicGroove: 0.9, chill: 0.08, focus: 0.32 },
  gym: { tempo: 0.88, energy: 0.98, danceability: 0.82, euphoric: 0.9, rhythmicGroove: 0.92, chill: 0.05 },
  running: { tempo: 0.9, energy: 0.94, euphoric: 0.86, rhythmicGroove: 0.88, chill: 0.1 },
  party: { energy: 0.92, danceability: 0.95, valence: 0.85, euphoric: 0.9, rhythmicGroove: 0.92, liveness: 0.45 },
  dance: { danceability: 0.96, rhythmicGroove: 0.92, tempo: 0.78, energy: 0.84, valence: 0.78, euphoric: 0.82 },
  upbeat: { valence: 0.9, energy: 0.86, tempo: 0.78, euphoric: 0.88, danceability: 0.82 },
  happy: { valence: 0.95, euphoric: 0.9, energy: 0.76, danceability: 0.76, melancholy: 0.05 },
  synth: { synthElectronic: 0.96, nocturnal: 0.72, energy: 0.72, danceability: 0.74, acousticness: 0.08 },
  synthwave: { synthElectronic: 0.98, nocturnal: 0.9, tempo: 0.72, energy: 0.78, rhythmicGroove: 0.82, acousticness: 0.05 },
  electronic: { synthElectronic: 0.95, energy: 0.78, danceability: 0.76, rhythmicGroove: 0.8, acousticness: 0.08 },
  drive: { nocturnal: 0.84, synthElectronic: 0.78, tempo: 0.7, energy: 0.72, rhythmicGroove: 0.8 },
  driving: { nocturnal: 0.84, synthElectronic: 0.78, tempo: 0.7, energy: 0.72, rhythmicGroove: 0.8 },
  hiphop: { rhythmicGroove: 0.9, speechiness: 0.72, energy: 0.74, danceability: 0.82, tempo: 0.56 },
  rap: { rhythmicGroove: 0.88, speechiness: 0.85, energy: 0.78, tempo: 0.62, instrumentalness: 0.05 },
  indie: { warmth: 0.76, acousticness: 0.58, chill: 0.68, valence: 0.54 },
  pop: { valence: 0.74, danceability: 0.82, energy: 0.76, euphoric: 0.74, tempo: 0.72, rhythmicGroove: 0.78 },
  disco: { danceability: 0.94, rhythmicGroove: 0.92, valence: 0.86, tempo: 0.74, euphoric: 0.84, synthElectronic: 0.7 },
  bollywood: { warmth: 0.78, valence: 0.56, acousticness: 0.52, euphoric: 0.62 },
  chill: { tempo: 0.34, energy: 0.28, chill: 0.96, warmth: 0.84, focus: 0.78 },
  relax: { tempo: 0.25, energy: 0.2, chill: 0.96, warmth: 0.86, acousticness: 0.7 },
  soft: { tempo: 0.28, energy: 0.22, warmth: 0.86, chill: 0.9, acousticness: 0.76 },
  groove: { rhythmicGroove: 0.94, danceability: 0.88, energy: 0.72, valence: 0.74 },
  dreamy: { chill: 0.84, warmth: 0.84, synthElectronic: 0.72, nocturnal: 0.76, focus: 0.68 },
  retro: { synthElectronic: 0.88, warmth: 0.78, nocturnal: 0.74, danceability: 0.78 },
  sufi: { warmth: 0.9, acousticness: 0.78, chill: 0.75, nocturnal: 0.72, focus: 0.7, melancholy: 0.52 },
  soul: { warmth: 0.88, acousticness: 0.65, rhythmicGroove: 0.72, valence: 0.58 },
};

function tokenizeVibeTerms(text: string): string[] {
  const rawTokens = text
    .toLowerCase()
    .replace(/[^a-z0-9-\s]/g, ' ')
    .trim()
    .split(/\s+/)
    .filter(Boolean);
  const expanded: string[] = [];
  for (const token of rawTokens) {
    expanded.push(token);
    if (token.includes('-')) {
      for (const part of token.split('-')) {
        if (part) expanded.push(part);
      }
      const joined = token.replace(/-/g, '');
      if (joined) expanded.push(joined);
    }
  }
  return expanded;
}

/**
 * Encodes free-form natural language queries (e.g. "lofi music for late night coding")
 * into the shared 16D L2-normalized vibe vector space.
 */
export function encodeTextToVibeVector(text: string): number[] {
  const clean = text.toLowerCase().replace(/[^a-z0-9-\s]/g, ' ').trim();
  if (!clean) {
    return attributesToVector(DEFAULT_ATTRIBUTES);
  }

  const tokens = tokenizeVibeTerms(clean);
  const accum = { ...DEFAULT_ATTRIBUTES };
  const weightSum = Object.fromEntries(AUDIO_VIBE_DIMENSIONS.map((d) => [d, 0.25])) as Record<
    keyof AudioAttributes,
    number
  >;
  // Start accumulator lightly weighted at default prior so sparse queries stay balanced
  for (const dim of AUDIO_VIBE_DIMENSIONS) {
    accum[dim] *= 0.25;
  }

  let matchedTokens = 0;
  for (const token of tokens) {
    if (!Object.hasOwn(VIBE_LEXICON, token)) continue;
    const profile = VIBE_LEXICON[token];
    matchedTokens += 1;
    for (const dim of AUDIO_VIBE_DIMENSIONS) {
      const value = profile[dim];
      if (typeof value === 'number') {
        accum[dim] += value * 1.4;
        weightSum[dim] += 1.4;
      }
    }
  }

  // Deterministic character-trigram hash projection so unrecognized phrases stay separable
  const subWeight = matchedTokens === 0 ? 0.55 : 0.08;
  const padded = ` ${clean} `;
  for (let i = 0; i <= padded.length - 3; i++) {
    const a = padded.charCodeAt(i);
    const b = padded.charCodeAt(i + 1);
    const c = padded.charCodeAt(i + 2);
    const dimIdx = (a * 31 + b * 17 + c * 13) % VECTOR_DIM;
    const dim = AUDIO_VIBE_DIMENSIONS[dimIdx];
    accum[dim] += subWeight * (((a + b + c) % 100) / 100);
    weightSum[dim] += subWeight;
  }

  const resolved = { ...DEFAULT_ATTRIBUTES };
  for (const dim of AUDIO_VIBE_DIMENSIONS) {
    resolved[dim] = accum[dim] / Math.max(1e-6, weightSum[dim]);
  }
  return attributesToVector(resolved);
}

/** Derives complete AudioAttributes when partial attributes are passed for track indexing. */
export function deriveAudioAttributes(
  metadataText: string,
  partial?: Partial<AudioAttributes>,
): AudioAttributes {
  const tokens = tokenizeVibeTerms(metadataText);

  const sums: Record<keyof AudioAttributes, number> = { ...DEFAULT_ATTRIBUTES };
  const weights: Record<keyof AudioAttributes, number> = {} as Record<keyof AudioAttributes, number>;
  for (const dim of AUDIO_VIBE_DIMENSIONS) {
    sums[dim] = DEFAULT_ATTRIBUTES[dim] * 0.6;
    weights[dim] = 0.6;
  }

  for (const token of tokens) {
    if (!Object.hasOwn(VIBE_LEXICON, token)) continue;
    const profile = VIBE_LEXICON[token];
    for (const dim of AUDIO_VIBE_DIMENSIONS) {
      const val = profile[dim];
      if (typeof val === 'number') {
        sums[dim] += val;
        weights[dim] += 1;
      }
    }
  }

  const derived: AudioAttributes = { ...DEFAULT_ATTRIBUTES };
  for (const dim of AUDIO_VIBE_DIMENSIONS) {
    const explicit = partial?.[dim];
    derived[dim] =
      typeof explicit === 'number' && Number.isFinite(explicit)
        ? Math.max(0, Math.min(1, explicit))
        : sums[dim] / weights[dim];
  }
  return derived;
}
