import type {
  IndexedField,
  IndexedPlaylist,
  IndexedTrack,
  InstantSuggestionItem,
  InvertedPosting,
} from './schema';

const FIELD_WEIGHTS: Record<IndexedField, number> = {
  title: 3.4,
  artist: 2.7,
  album: 1.45,
  tags: 1.55,
  lyrics: 1.25,
  albumDescription: 1.05,
};

const STOP_WORDS = new Set([
  'a', 'an', 'the', 'of', 'for', 'to', 'in', 'on', 'with', 'and', 'or', 'music', 'song', 'songs',
]);

export function tokenizeText(raw: string, dropStopWords = false): string[] {
  const normalized = raw
    .normalize('NFKD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();
  if (!normalized) return [];
  const parts = normalized.split(/\s+/);
  return dropStopWords ? parts.filter((t) => t.length > 0 && !STOP_WORDS.has(t)) : parts;
}

/**
 * Optimal string alignment / Damerau-Levenshtein edit distance supporting
 * transpositions (e.g. "lgihts" -> "lights" = 1 edit) and phonetic typos ("lites" -> "lights" = 2).
 */
export function damerauLevenshtein(a: string, b: string): number {
  const n = a.length;
  const m = b.length;
  if (n === 0) return m;
  if (m === 0) return n;

  const dp: number[][] = Array.from({ length: n + 1 }, () => new Array<number>(m + 1).fill(0));
  for (let i = 0; i <= n; i++) dp[i][0] = i;
  for (let j = 0; j <= m; j++) dp[0][j] = j;

  for (let i = 1; i <= n; i++) {
    for (let j = 1; j <= m; j++) {
      const cost = a[i - 1] === b[j - 1] ? 0 : 1;
      let best = Math.min(
        dp[i - 1][j] + 1,
        dp[i][j - 1] + 1,
        dp[i - 1][j - 1] + cost,
      );
      if (i > 1 && j > 1 && a[i - 1] === b[j - 2] && a[i - 2] === b[j - 1]) {
        best = Math.min(best, dp[i - 2][j - 2] + 1);
      }
      dp[i][j] = best;
    }
  }
  return dp[n][m];
}

/** Phonetic skeleton reduction (double-letter fold + silent gh/ck/ph normalization) for typo recovery. */
export function phoneticKey(token: string): string {
  return token
    .toLowerCase()
    .replace(/ph/g, 'f')
    .replace(/ight/g, 'ite')
    .replace(/igh/g, 'i')
    .replace(/gh(?=[ts]|$)/g, '')
    .replace(/ck/g, 'k')
    .replace(/ee+/g, 'e')
    .replace(/oo+/g, 'u')
    .replace(/(.)\1+/g, '$1');
}

interface TrieEntry {
  text: string;
  normalized: string;
  kind: 'track' | 'artist' | 'playlist' | 'query';
  targetId?: string;
  subtitle?: string;
  popularity: number;
}

class TrieNode {
  readonly children = new Map<string, TrieNode>();
  entries: TrieEntry[] = [];
}

/**
 * Character-level Prefix Trie supporting real-time Neural Instant Search
 * with fuzzy trigram fallback when exact prefix yields sparse hits.
 */
export class CharacterPrefixTrie {
  private readonly root = new TrieNode();
  private readonly allEntries: TrieEntry[] = [];
  private readonly seenKeys = new Set<string>();

  clear(): void {
    this.root.children.clear();
    this.root.entries = [];
    this.allEntries.length = 0;
    this.seenKeys.clear();
  }

  insert(entry: Omit<TrieEntry, 'normalized'>): void {
    const cleanText = entry.text.trim();
    const normalized = tokenizeText(cleanText).join(' ');
    if (!normalized) return;

    const dedupeKey = `${entry.kind}:${normalized}:${entry.targetId ?? ''}`;
    if (this.seenKeys.has(dedupeKey)) return;
    this.seenKeys.add(dedupeKey);

    const fullEntry: TrieEntry = { ...entry, text: cleanText, normalized };
    this.allEntries.push(fullEntry);

    // Insert starting at full string AND each word boundary for multi-word instant matching
    const slices = new Set<string>([normalized]);
    const words = normalized.split(' ');
    for (let i = 1; i < words.length; i++) {
      slices.add(words.slice(i).join(' '));
    }

    for (const slice of slices) {
      let node = this.root;
      for (const ch of slice) {
        let child = node.children.get(ch);
        if (!child) {
          child = new TrieNode();
          node.children.set(ch, child);
        }
        node = child;
        if (node.entries.length < 18) {
          node.entries.push(fullEntry);
          node.entries.sort((a, b) => b.popularity - a.popularity);
        } else if (fullEntry.popularity > node.entries[node.entries.length - 1].popularity) {
          node.entries[node.entries.length - 1] = fullEntry;
          node.entries.sort((a, b) => b.popularity - a.popularity);
        }
      }
    }
  }

  suggest(rawPrefix: string, limit = 6): InstantSuggestionItem[] {
    const normalized = tokenizeText(rawPrefix).join(' ');
    if (!normalized) return [];

    let node: TrieNode | undefined = this.root;
    for (const ch of normalized) {
      node = node.children.get(ch);
      if (!node) break;
    }

    const out: InstantSuggestionItem[] = [];
    const seen = new Set<string>();

    if (node) {
      for (const item of node.entries) {
        const key = `${item.kind}:${item.normalized}`;
        if (!seen.has(key)) {
          seen.add(key);
          out.push({
            text: item.text,
            kind: item.kind,
            targetId: item.targetId,
            subtitle: item.subtitle,
            typoCorrected: false,
          });
          if (out.length >= limit) return out;
        }
      }
    }

    // Fuzzy character n-gram / edit fallback if prefix had < limit matches
    if (out.length < limit) {
      const scoredFuzzy: Array<{ entry: TrieEntry; score: number }> = [];
      for (const entry of this.allEntries) {
        const key = `${entry.kind}:${entry.normalized}`;
        if (seen.has(key)) continue;
        const sim = characterNGramSimilarity(normalized, entry.normalized);
        const edit =
          Math.abs(normalized.length - entry.normalized.length) <= 3
            ? damerauLevenshtein(normalized, entry.normalized)
            : 99;
        if (sim >= 0.36 || edit <= 2) {
          const bonus = edit <= 2 ? (3 - edit) * 0.25 : 0;
          scoredFuzzy.push({
            entry,
            score: sim + bonus + (entry.popularity / 100) * 0.2,
          });
        }
      }
      scoredFuzzy.sort((a, b) => b.score - a.score);
      for (const match of scoredFuzzy) {
        const key = `${match.entry.kind}:${match.entry.normalized}`;
        if (!seen.has(key)) {
          seen.add(key);
          out.push({
            text: match.entry.text,
            kind: match.entry.kind,
            targetId: match.entry.targetId,
            subtitle: match.entry.subtitle,
            typoCorrected: true,
          });
          if (out.length >= limit) break;
        }
      }
    }

    return out;
  }
}

function characterNGramSimilarity(a: string, b: string): number {
  const paddedA = `  ${a} `;
  const paddedB = `  ${b} `;
  const setA = new Set<string>();
  const setB = new Set<string>();
  for (let i = 0; i <= paddedA.length - 3; i++) setA.add(paddedA.slice(i, i + 3));
  for (let i = 0; i <= paddedB.length - 3; i++) setB.add(paddedB.slice(i, i + 3));
  let inter = 0;
  for (const g of setA) {
    if (setB.has(g)) inter += 1;
  }
  const union = setA.size + setB.size - inter;
  return union > 0 ? inter / union : 0;
}

export interface TextSearchHit {
  docId: string;
  bm25Score: number;
  bm25Normalized: number;
  matchedTerms: string[];
  typoCorrectedFrom?: string;
}

export interface TextSearchOutput {
  correctedQuery: string | null;
  didYouMean: string | null;
  hits: TextSearchHit[];
}

/**
 * Inverted Index + Okapi BM25 + Fuzzy Auto-Correction Engine across track and playlist metadata.
 */
export class InvertedTextIndex {
  private readonly postings = new Map<string, InvertedPosting[]>();
  private readonly docTermSet = new Map<string, Set<string>>();
  private readonly fieldLengths = new Map<string, Record<IndexedField, number>>();
  private readonly docPopularity = new Map<string, number>();
  private readonly vocabDocFreq = new Map<string, number>();
  private readonly docs = new Map<string, IndexedTrack>();
  private readonly playlists = new Map<string, IndexedPlaylist>();
  private readonly trie = new CharacterPrefixTrie();

  private readonly k1 = 1.5;
  private readonly b = 0.75;

  private avgFieldLength: Record<IndexedField, number> = {
    title: 3,
    artist: 2,
    album: 2,
    tags: 4,
    lyrics: 15,
    albumDescription: 14,
  };

  rebuild(tracks: IndexedTrack[], playlists: IndexedPlaylist[] = []): void {
    this.postings.clear();
    this.docTermSet.clear();
    this.fieldLengths.clear();
    this.docPopularity.clear();
    this.vocabDocFreq.clear();
    this.docs.clear();
    this.playlists.clear();
    this.trie.clear();

    const fieldTotals: Record<IndexedField, number> = {
      title: 0,
      artist: 0,
      album: 0,
      tags: 0,
      lyrics: 0,
      albumDescription: 0,
    };

    const artistStats = new Map<string, { name: string; popularity: number; topTrackId: string }>();

    for (const track of tracks) {
      this.docs.set(track.id, track);
      this.docPopularity.set(track.id, track.popularity);
      const uniqueTerms = new Set<string>();
      const lengths: Record<IndexedField, number> = {
        title: 0,
        artist: 0,
        album: 0,
        tags: 0,
        lyrics: 0,
        albumDescription: 0,
      };

      const fields: Array<[IndexedField, string]> = [
        ['title', track.title],
        ['artist', track.artist],
        ['album', track.album],
        ['tags', [...track.genres, ...track.moods].join(' ')],
        ['lyrics', track.lyrics],
        ['albumDescription', track.albumDescription],
      ];

      for (const [field, text] of fields) {
        const tokens = tokenizeText(text, field === 'lyrics' || field === 'albumDescription');
        lengths[field] = tokens.length;
        fieldTotals[field] += tokens.length;

        const tfMap = new Map<string, number>();
        for (const tok of tokens) {
          tfMap.set(tok, (tfMap.get(tok) ?? 0) + 1);
          uniqueTerms.add(tok);
        }

        for (const [term, tf] of tfMap) {
          let list = this.postings.get(term);
          if (!list) {
            list = [];
            this.postings.set(term, list);
          }
          list.push({ docId: track.id, field, tf });
        }
      }

      this.fieldLengths.set(track.id, lengths);
      this.docTermSet.set(track.id, uniqueTerms);
      for (const term of uniqueTerms) {
        this.vocabDocFreq.set(term, (this.vocabDocFreq.get(term) ?? 0) + 1);
      }

      this.trie.insert({
        text: track.title,
        kind: 'track',
        targetId: track.id,
        subtitle: track.artist,
        popularity: track.popularity,
      });

      for (const artistPart of track.artist.split(/\s*,\s*/).map((s) => s.trim()).filter(Boolean)) {
        const key = artistPart.toLowerCase();
        const prev = artistStats.get(key);
        if (!prev || track.popularity > prev.popularity) {
          artistStats.set(key, {
            name: artistPart,
            popularity: track.popularity,
            topTrackId: track.id,
          });
        }
      }
    }

    for (const [, artist] of artistStats) {
      this.trie.insert({
        text: artist.name,
        kind: 'artist',
        targetId: artist.topTrackId,
        subtitle: 'Artist',
        popularity: artist.popularity + 2,
      });
    }

    for (const pl of playlists) {
      this.playlists.set(pl.id, pl);
      this.trie.insert({
        text: pl.name,
        kind: 'playlist',
        targetId: pl.id,
        subtitle: `Playlist · ${pl.creator}`,
        popularity: pl.popularity,
      });
    }

    const totalDocs = Math.max(1, tracks.length);
    for (const field of Object.keys(fieldTotals) as IndexedField[]) {
      this.avgFieldLength[field] = Math.max(1, fieldTotals[field] / totalDocs);
    }
  }

  /** Serializes inverted index entries for SQLite persistence. */
  exportInvertedEntries(): Array<{ term: string; postings: InvertedPosting[]; df: number }> {
    const out: Array<{ term: string; postings: InvertedPosting[]; df: number }> = [];
    for (const [term, postings] of this.postings) {
      out.push({
        term,
        postings,
        df: this.vocabDocFreq.get(term) ?? 0,
      });
    }
    return out;
  }

  /** Neural Instant Search suggestions using character prefix trie + fuzzy trigram fallback. */
  suggestInstant(query: string, limit = 6): InstantSuggestionItem[] {
    return this.trie.suggest(query, limit);
  }

  /** Resolves the best vocabulary token replacement for a misspelled term with sibling co-occurrence context. */
  resolveTypoToken(
    token: string,
    contextDocIds?: Set<string>,
  ): { resolved: string; weight: number; wasCorrected: boolean } {
    if (this.postings.has(token)) {
      return { resolved: token, weight: 1.0, wasCorrected: false };
    }
    if (token.length <= 2) {
      let bestPrefix = '';
      let bestDf = -1;
      for (const [vocabTerm, df] of this.vocabDocFreq) {
        if (vocabTerm.startsWith(token) && df > bestDf) {
          bestPrefix = vocabTerm;
          bestDf = df;
        }
      }
      return bestPrefix
        ? { resolved: bestPrefix, weight: 0.72, wasCorrected: false }
        : { resolved: token, weight: 1.0, wasCorrected: false };
    }

    const maxEdit = token.length >= 5 ? 2 : 1;
    const tokenPhonetic = phoneticKey(token);
    let bestTerm = '';
    let bestScore = -Infinity;

    for (const [vocabTerm, df] of this.vocabDocFreq) {
      const lenDiff = Math.abs(vocabTerm.length - token.length);
      if (lenDiff > maxEdit && !vocabTerm.startsWith(token)) continue;

      const postings = this.postings.get(vocabTerm) ?? [];
      let coOccursInPrimary = false;
      let coOccursAnywhere = false;
      let inPrimaryField = false;
      for (const p of postings) {
        const isPrimary = p.field === 'title' || p.field === 'artist';
        if (isPrimary) {
          inPrimaryField = true;
        }
        if (contextDocIds && contextDocIds.has(p.docId)) {
          coOccursAnywhere = true;
          if (isPrimary) coOccursInPrimary = true;
        }
      }
      const contextBonus = coOccursInPrimary ? 4.5 : (coOccursAnywhere ? 1.5 : 0);
      const fieldBonus = inPrimaryField ? 0.75 : 0;

      if (vocabTerm.startsWith(token)) {
        const prefixScore = 3.0 - lenDiff * 0.1 + contextBonus + fieldBonus + Math.log1p(df) * 0.18;
        if (prefixScore > bestScore) {
          bestScore = prefixScore;
          bestTerm = vocabTerm;
        }
        continue;
      }

      const dist = damerauLevenshtein(token, vocabTerm);
      const pKeyMatch = phoneticKey(vocabTerm) === tokenPhonetic;
      if (dist <= maxEdit || (pKeyMatch && dist <= maxEdit + 1)) {
        const firstCharBonus = vocabTerm[0] === token[0] ? 0.45 : 0;
        const phoneticBonus = pKeyMatch ? 1.85 : 0;
        const score =
          3.2 -
          dist * 1.15 +
          firstCharBonus +
          phoneticBonus +
          contextBonus +
          fieldBonus +
          Math.log1p(df) * 0.18;
        if (score > bestScore) {
          bestScore = score;
          bestTerm = vocabTerm;
        }
      }
    }

    if (!bestTerm) {
      return { resolved: token, weight: 1.0, wasCorrected: false };
    }
    const isPrefixOnly = bestTerm.startsWith(token);
    return {
      resolved: bestTerm,
      weight: isPrefixOnly ? 0.85 : 0.92,
      wasCorrected: !isPrefixOnly,
    };
  }

  /**
   * Executes Okapi BM25 search with fuzzy typo auto-correction across all indexed tracks.
   */
  search(query: string, limit = 25): TextSearchOutput {
    const rawTokens = tokenizeText(query, false);
    if (rawTokens.length === 0) {
      return { correctedQuery: null, didYouMean: null, hits: [] };
    }

    const totalDocs = Math.max(1, this.docs.size);
    const contextDocIds = new Set<string>();
    for (const tok of rawTokens) {
      const posts = this.postings.get(tok);
      if (!posts) continue;
      for (const p of posts) {
        if (p.field === 'title' || p.field === 'artist' || p.field === 'album') {
          contextDocIds.add(p.docId);
        }
      }
    }

    const resolvedTokens: Array<{
      original: string;
      term: string;
      weight: number;
      wasCorrected: boolean;
    }> = [];

    let anyCorrected = false;
    for (const tok of rawTokens) {
      const res = this.resolveTypoToken(tok, contextDocIds.size > 0 ? contextDocIds : undefined);
      if (res.wasCorrected) anyCorrected = true;
      resolvedTokens.push({
        original: tok,
        term: res.resolved,
        weight: res.weight,
        wasCorrected: res.wasCorrected,
      });
    }

    const docScores = new Map<string, number>();
    const matchedTermsByDoc = new Map<string, Set<string>>();

    for (const qItem of resolvedTokens) {
      const postings = this.postings.get(qItem.term);
      if (!postings || postings.length === 0) continue;

      const df = this.vocabDocFreq.get(qItem.term) ?? 1;
      const idf = Math.log(1 + (totalDocs - df + 0.5) / (df + 0.5));

      for (const post of postings) {
        const lengths = this.fieldLengths.get(post.docId);
        if (!lengths) continue;
        const dl = Math.max(1, lengths[post.field]);
        const avgdl = this.avgFieldLength[post.field];
        const numerator = post.tf * (this.k1 + 1);
        const denominator = post.tf + this.k1 * (1 - this.b + this.b * (dl / avgdl));
        const bm25Term = idf * (numerator / denominator) * FIELD_WEIGHTS[post.field] * qItem.weight;

        docScores.set(post.docId, (docScores.get(post.docId) ?? 0) + bm25Term);
        let set = matchedTermsByDoc.get(post.docId);
        if (!set) {
          set = new Set<string>();
          matchedTermsByDoc.set(post.docId, set);
        }
        set.add(qItem.term);
      }
    }

    // Bonus for matching consecutive query terms together in title or artist phrase
    const resolvedPhrase = resolvedTokens.map((r) => r.term).join(' ');
    for (const [docId, track] of this.docs) {
      const titleNorm = tokenizeText(track.title).join(' ');
      const artistNorm = tokenizeText(track.artist).join(' ');
      if (titleNorm === resolvedPhrase) {
        docScores.set(docId, (docScores.get(docId) ?? 0) + 6.5);
      } else if (titleNorm.startsWith(resolvedPhrase)) {
        docScores.set(docId, (docScores.get(docId) ?? 0) + 4.2);
      } else if (titleNorm.includes(resolvedPhrase) || artistNorm.includes(resolvedPhrase)) {
        docScores.set(docId, (docScores.get(docId) ?? 0) + 2.4);
      }
    }

    let maxScore = 0;
    for (const s of docScores.values()) {
      if (s > maxScore) maxScore = s;
    }

    const hits: TextSearchHit[] = [];
    for (const [docId, score] of docScores) {
      if (score <= 0) continue;
      hits.push({
        docId,
        bm25Score: Number(score.toFixed(4)),
        bm25Normalized: maxScore > 0 ? Number((score / maxScore).toFixed(4)) : 0,
        matchedTerms: Array.from(matchedTermsByDoc.get(docId) ?? []),
        typoCorrectedFrom: anyCorrected ? query.trim() : undefined,
      });
    }

    hits.sort((a, b) => {
      const cmp = b.bm25Score - a.bm25Score;
      if (Math.abs(cmp) > 1e-6) return cmp;
      return (this.docPopularity.get(b.docId) ?? 0) - (this.docPopularity.get(a.docId) ?? 0);
    });

    const correctedQuery = anyCorrected
      ? resolvedTokens
          .map((t) => t.term.replace(/^\w/, (c) => c.toUpperCase()))
          .join(' ')
      : null;

    return {
      correctedQuery,
      didYouMean: correctedQuery,
      hits: hits.slice(0, limit),
    };
  }

  /** Scores indexed playlists using weighted field overlap across name, description, and vibeTags. */
  searchPlaylists(query: string): Array<{ playlist: IndexedPlaylist; bm25Score: number }> {
    const rawTokens = tokenizeText(query, false);
    if (rawTokens.length === 0) return [];
    const resolvedTerms = rawTokens.map((t) => this.resolveTypoToken(t).resolved);
    const out: Array<{ playlist: IndexedPlaylist; bm25Score: number }> = [];

    for (const pl of this.playlists.values()) {
      const nameTokens = new Set(tokenizeText(pl.name));
      const descTokens = new Set(tokenizeText(`${pl.description} ${pl.vibeTags.join(' ')}`));
      let score = 0;
      for (const term of resolvedTerms) {
        if (nameTokens.has(term)) score += 3.0;
        else if (descTokens.has(term)) score += 1.4;
      }
      if (score > 0) {
        out.push({ playlist: pl, bm25Score: Number(score.toFixed(4)) });
      }
    }
    out.sort((a, b) => b.bm25Score - a.bm25Score);
    return out;
  }
}
