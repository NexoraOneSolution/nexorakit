import { getCatalog } from './tauri';
import type { CatalogApp, Preset } from './types';

const CATEGORY_ORDER = ['Browsers', 'Office & PDF', 'Communication', 'Media', 'Developer', 'Utilities', 'Remote Access', 'Security', 'Runtimes', 'Gaming'];

export function catalogIconUrl(icon: string): string {
  if (!/^icons\/[a-z0-9._-]+\.(png|svg)$/i.test(icon)) return '';
  const fileName = icon.slice('icons/'.length);
  const prefix = import.meta.env.DEV ? '/__catalog/icons/' : '/catalog/icons/';
  return `${prefix}${encodeURIComponent(fileName)}`;
}

class CatalogStore {
  apps = $state<CatalogApp[]>([]);
  presets = $state<Preset[]>([]);
  loading = $state(true);
  error = $state('');
  #os = 'windows';

  async load(os: string) {
    this.#os = os;
    this.loading = true;
    this.error = '';
    try {
      const c = await getCatalog();
      const forOs = (a: CatalogApp) => !a.os || a.os.length === 0 || a.os.map((x) => x.toLowerCase()).includes(os);
      this.apps = c.apps.filter(forOs).sort((a, b) => a.name.localeCompare(b.name));
      const known = new Set(this.apps.map((a) => a.id));
      this.presets = c.presets
        .map((p) => ({ ...p, apps: p.apps.filter((id) => known.has(id)) }))
        .filter((p) => p.apps.length > 0);
    } catch (e) {
      this.error = String(e);
    } finally {
      this.loading = false;
    }
  }

  get categories(): string[] {
    const present = new Set(this.apps.map((a) => a.category));
    const ordered = CATEGORY_ORDER.filter((c) => present.has(c));
    const rest = [...present].filter((c) => !CATEGORY_ORDER.includes(c)).sort();
    return [...ordered, ...rest];
  }

  byId(id: string) {
    return this.apps.find((a) => a.id === id);
  }

  get os() {
    return this.#os;
  }
}

export const catalog = new CatalogStore();
