import { VECTOR_DIM } from './schema';
import { angularDistance, cosineSimilarity, dotProduct, normalizeVector } from './vectorMath';

export interface VectorEntry {
  id: string;
  vector: number[];
}

export interface VectorMatch {
  id: string;
  cosineSimilarity: number;
  angularDistance: number;
}

type AnnoyNode =
  | { kind: 'leaf'; itemIndices: number[] }
  | { kind: 'split'; normal: number[]; left: AnnoyNode; right: AnnoyNode };

/** Deterministic Mulberry32 PRNG so Annoy tree splits are repeatable across runs. */
function createSeededRng(seed: number): () => number {
  let state = seed >>> 0;
  return () => {
    state = (state + 0x6d2b79f5) >>> 0;
    let t = Math.imul(state ^ (state >>> 15), 1 | state);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/**
 * Spotify Annoy-inspired Random Projection Forest (Approximate Nearest Neighbors Oh Yeah)
 * supporting fast angular / cosine distance lookups over multi-dimensional track embeddings.
 */
export class AnnoyVectorIndex {
  private readonly dimension: number;
  private readonly nTrees: number;
  private readonly maxLeafSize: number;

  private items: Array<{ id: string; vector: number[] }> = [];
  private idToIndex = new Map<string, number>();
  private trees: AnnoyNode[] = [];

  constructor(options?: { dimension?: number; nTrees?: number; maxLeafSize?: number }) {
    this.dimension = options?.dimension ?? VECTOR_DIM;
    this.nTrees = options?.nTrees ?? 12;
    this.maxLeafSize = options?.maxLeafSize ?? 4;
  }

  get size(): number {
    return this.items.length;
  }

  get treeCount(): number {
    return this.trees.length;
  }

  buildIndex(entries: VectorEntry[]): void {
    this.items = entries.map((e) => ({
      id: e.id,
      vector: normalizeVector(
        e.vector.length === this.dimension
          ? e.vector
          : [...e.vector, ...new Array<number>(Math.max(0, this.dimension - e.vector.length)).fill(0)].slice(
              0,
              this.dimension,
            ),
      ),
    }));

    this.idToIndex.clear();
    this.items.forEach((item, idx) => this.idToIndex.set(item.id, idx));

    const allIndices = this.items.map((_, idx) => idx);
    this.trees = [];
    if (allIndices.length === 0) return;

    for (let t = 0; t < this.nTrees; t++) {
      const rng = createSeededRng(0x9e3779b9 ^ ((t + 1) * 2654435761));
      this.trees.push(this.buildTreeNode(allIndices, rng, 0));
    }
  }

  private buildTreeNode(indices: number[], rng: () => number, depth: number): AnnoyNode {
    if (indices.length <= this.maxLeafSize || depth >= 16) {
      return { kind: 'leaf', itemIndices: indices };
    }

    // Two-means-like random hyperplane sample (Annoy splitting rule on normalized hypersphere)
    const idxA = indices[Math.floor(rng() * indices.length)];
    let idxB = indices[Math.floor(rng() * indices.length)];
    for (let retry = 0; retry < 4 && idxB === idxA; retry++) {
      idxB = indices[Math.floor(rng() * indices.length)];
    }

    const vA = this.items[idxA].vector;
    const vB = this.items[idxB].vector;
    const diff = new Array<number>(this.dimension);
    let nonZero = 0;
    for (let d = 0; d < this.dimension; d++) {
      const delta = vA[d] - vB[d];
      diff[d] = delta;
      nonZero += Math.abs(delta);
    }

    if (nonZero <= 1e-8) {
      // Degenerate identical points: split along random hyperplane
      for (let d = 0; d < this.dimension; d++) {
        diff[d] = rng() - 0.5;
      }
    }

    const normal = normalizeVector(diff);
    const left: number[] = [];
    const right: number[] = [];

    for (const idx of indices) {
      const proj = dotProduct(normal, this.items[idx].vector);
      if (proj >= 0) {
        right.push(idx);
      } else {
        left.push(idx);
      }
    }

    if (left.length === 0 || right.length === 0) {
      return { kind: 'leaf', itemIndices: indices };
    }

    return {
      kind: 'split',
      normal,
      left: this.buildTreeNode(left, rng, depth + 1),
      right: this.buildTreeNode(right, rng, depth + 1),
    };
  }

  /**
   * Beam-searches across the Annoy Random Projection Forest and returns top-K nearest neighbors
   * ordered by cosine similarity or angular distance.
   */
  queryNearest(
    queryVector: readonly number[],
    options?: { topK?: number; searchK?: number; metric?: 'cosine' | 'angular' },
  ): VectorMatch[] {
    if (this.items.length === 0) return [];
    const topK = Math.max(1, options?.topK ?? 20);
    const searchK = Math.max(topK * 3, options?.searchK ?? Math.max(64, topK * 4));
    const metric = options?.metric ?? 'cosine';
    const normQuery = normalizeVector([...queryVector]);

    // Priority queue of unexplored tree nodes sorted descending by hyperplane split margin
    const queue: Array<{ priority: number; node: AnnoyNode }> = this.trees.map((tree) => ({
      priority: Number.POSITIVE_INFINITY,
      node: tree,
    }));

    const candidateSet = new Set<number>();

    while (queue.length > 0 && candidateSet.size < searchK) {
      // Pop highest-priority node (forest is shallow, ~12 roots)
      let bestIdx = 0;
      for (let i = 1; i < queue.length; i++) {
        if (queue[i].priority > queue[bestIdx].priority) {
          bestIdx = i;
        }
      }
      const { priority, node } = queue[bestIdx];
      queue[bestIdx] = queue[queue.length - 1];
      queue.pop();

      if (node.kind === 'leaf') {
        for (const itemIdx of node.itemIndices) {
          candidateSet.add(itemIdx);
        }
        continue;
      }

      const margin = dotProduct(node.normal, normQuery);
      const preferred = margin >= 0 ? node.right : node.left;
      const alternate = margin >= 0 ? node.left : node.right;
      const altMargin = Math.min(priority, -Math.abs(margin));

      queue.push({ priority: Math.min(priority, Math.abs(margin)), node: preferred });
      queue.push({ priority: altMargin, node: alternate });
    }

    // Fallback scan if beam search collected fewer than min(topK, items.length) candidates
    if (candidateSet.size < Math.min(topK, this.items.length)) {
      for (let i = 0; i < this.items.length; i++) {
        candidateSet.add(i);
      }
    }

    const scored: VectorMatch[] = [];
    for (const idx of candidateSet) {
      const item = this.items[idx];
      const cos = cosineSimilarity(normQuery, item.vector);
      const ang = angularDistance(normQuery, item.vector);
      scored.push({
        id: item.id,
        cosineSimilarity: Number(cos.toFixed(5)),
        angularDistance: Number(ang.toFixed(5)),
      });
    }

    scored.sort((a, b) =>
      metric === 'angular'
        ? a.angularDistance - b.angularDistance
        : b.cosineSimilarity - a.cosineSimilarity,
    );

    return scored.slice(0, topK);
  }
}
