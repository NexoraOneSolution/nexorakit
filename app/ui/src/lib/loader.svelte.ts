import { query } from './tools';
import { engine } from './engine.svelte';

/**
 * Shared cache for read-only tool results, so pages open instantly instead of scanning again
 * every time:
 * - the last result is shown at once (also right after the app starts, from local storage);
 * - it is re-read quietly in the background when it is older than FRESH_MS, when the app was
 *   restarted, or when a task finished since it was read (installing, cleaning, ...);
 * - a scan keeps running when you switch pages, and the page picks the result up when you return;
 * - `load(true)` (Refresh / Re-check buttons) always scans again.
 */
const FRESH_MS = 10 * 60 * 1000;
const STORE_PREFIX = 'nk.query.';
const STORE_MAX_CHARS = 1_500_000;
/** Never written to disk: licence details and per-printer diagnostics stay in memory only. */
const MEMORY_ONLY = new Set(['license.status', 'printers.diagnostics']);

interface Entry {
  data: unknown;
  at: number;
  /** engine.finishedCount when read; -1 for results restored from a previous app run. */
  finished: number;
}

const cache = new Map<string, Entry>();
const inflight = new Map<string, Promise<unknown>>();

function keyOf(tool: string, args: Record<string, unknown>) {
  return `${tool}:${JSON.stringify(args)}`;
}

function restore(key: string, tool: string): Entry | undefined {
  const hit = cache.get(key);
  if (hit || MEMORY_ONLY.has(tool) || typeof localStorage === 'undefined') return hit;
  try {
    const raw = localStorage.getItem(STORE_PREFIX + key);
    if (!raw) return undefined;
    const saved = JSON.parse(raw) as { data: unknown; at: number };
    const entry: Entry = { data: saved.data, at: saved.at, finished: -1 };
    cache.set(key, entry);
    return entry;
  } catch {
    return undefined;
  }
}

function remember(key: string, tool: string, data: unknown) {
  cache.set(key, { data, at: Date.now(), finished: engine.finishedCount });
  if (MEMORY_ONLY.has(tool) || typeof localStorage === 'undefined') return;
  try {
    const raw = JSON.stringify({ data, at: Date.now() });
    if (raw.length <= STORE_MAX_CHARS) localStorage.setItem(STORE_PREFIX + key, raw);
  } catch {
    /* storage full: the in-memory cache still works */
  }
}

function isFresh(e: Entry) {
  return e.finished === engine.finishedCount && Date.now() - e.at < FRESH_MS;
}

/** One scan per tool+args at a time; callers that arrive later share it. */
function fetchShared<T>(key: string, tool: string, args: Record<string, unknown>): Promise<T> {
  let p = inflight.get(key) as Promise<T> | undefined;
  if (!p) {
    p = query<T>(tool, args)
      .then((d) => {
        remember(key, tool, d);
        return d;
      })
      .finally(() => inflight.delete(key));
    inflight.set(key, p);
  }
  return p;
}

/** Loads a read-only tool's data with loading / error state. `load(true)` forces a new scan. */
export function useQuery<T>(tool: string, args: () => Record<string, unknown> = () => ({})) {
  const first = restore(keyOf(tool, args()), tool);
  const s = $state({
    data: (first?.data ?? null) as T | null,
    loading: !first,
    refreshing: false,
    updatedAt: first?.at ?? 0,
    error: ''
  });
  let seq = 0;

  async function load(force = false) {
    const a = args();
    const key = keyOf(tool, a);
    const my = ++seq;
    const cached = restore(key, tool);
    if (cached) {
      s.data = cached.data as T;
      s.updatedAt = cached.at;
      s.error = '';
      s.loading = false;
      if (!force && isFresh(cached)) return;
    }
    // With something already on screen this is a quiet background refresh.
    s.loading = !cached;
    s.refreshing = !!cached;
    s.error = '';
    try {
      const d = await fetchShared<T>(key, tool, a);
      if (my === seq) {
        s.data = d;
        s.updatedAt = Date.now();
      }
    } catch (e) {
      // A failed background refresh keeps the older result on screen; a failed first load shows the error.
      if (my === seq && (!cached || force)) s.error = String(e).replace(/^Error:\s*/, '');
    } finally {
      if (my === seq) {
        s.loading = false;
        s.refreshing = false;
      }
    }
  }

  return {
    get data() { return s.data; },
    get loading() { return s.loading; },
    /** True while cached data is shown and a newer scan is running in the background. */
    get refreshing() { return s.refreshing; },
    /** When the shown data was read (ms since epoch), 0 if never. */
    get updatedAt() { return s.updatedAt; },
    get error() { return s.error; },
    load
  };
}
