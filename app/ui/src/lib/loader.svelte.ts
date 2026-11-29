import { query } from './tools';

/** Loads a read-only tool's data with loading / error state. Call `load()` to refresh. */
export function useQuery<T>(tool: string, args: () => Record<string, unknown> = () => ({})) {
  const s = $state({ data: null as T | null, loading: true, error: '' });
  let seq = 0;

  async function load() {
    const my = ++seq;
    s.loading = true;
    s.error = '';
    try {
      const d = await query<T>(tool, args());
      if (my === seq) s.data = d;
    } catch (e) {
      if (my === seq) s.error = String(e).replace(/^Error:\s*/, '');
    } finally {
      if (my === seq) s.loading = false;
    }
  }

  return {
    get data() { return s.data; },
    get loading() { return s.loading; },
    get error() { return s.error; },
    load
  };
}
