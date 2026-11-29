interface Bucket {
  count: number;
  resetAt: number;
}

const MAX_BUCKETS = 20_000;
const PRUNE_EVERY_CALLS = 250;
const buckets = new Map<string, Bucket>();
let callsSincePrune = 0;

function pruneExpiredBuckets(now: number): void {
  for (const [key, bucket] of buckets) {
    if (bucket.resetAt <= now) {
      buckets.delete(key);
    }
  }
  while (buckets.size > MAX_BUCKETS) {
    const oldestKey = buckets.keys().next().value;
    if (oldestKey === undefined) break;
    buckets.delete(oldestKey);
  }
}

export function checkRateLimit(key: string, maxRequests: number, windowMs: number): boolean {
  const now = Date.now();
  callsSincePrune += 1;
  if (callsSincePrune >= PRUNE_EVERY_CALLS || buckets.size > MAX_BUCKETS) {
    callsSincePrune = 0;
    pruneExpiredBuckets(now);
  }

  const current = buckets.get(key);
  if (!current || current.resetAt <= now) {
    buckets.set(key, { count: 1, resetAt: now + windowMs });
    return true;
  }
  if (current.count >= maxRequests) {
    return false;
  }
  current.count += 1;
  return true;
}

export function getClientIp(headers: Headers): string {
  return (
    headers.get('x-forwarded-for')?.split(',')[0]?.trim() ||
    headers.get('x-real-ip') ||
    '127.0.0.1'
  );
}
