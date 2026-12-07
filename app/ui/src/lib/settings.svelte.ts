import type { PageId } from './types';

export type ThemeChoice = 'system' | 'dark' | 'light';

interface Persisted {
  theme: ThemeChoice;
  autoUpdate: boolean;
  onboarded: boolean;
  selection: string[];
  /** Page that opens when the app starts. */
  startPage: PageId;
  /** Pages the user switched off (hidden from the sidebar and search). */
  hiddenPages: PageId[];
  lastTask?: { label: string; result: string; at: string };
  /** Folder for PC backups; empty means the default (user folder / NexoraOne Kit Backups). */
  backupFolder?: string;
  /** Optional add-ons the user installed (they ship inside the signed app; installing turns them on). */
  addons?: string[];
}

const KEY = 'nexorakit.settings.v1';
const defaults: Persisted = { theme: 'system', autoUpdate: true, onboarded: false, selection: [], startPage: 'home', hiddenPages: [] };

/** Pages that can never be switched off (otherwise the user could lock themselves out). */
export const ALWAYS_ON: PageId[] = ['home', 'settings', 'about', 'addons'];

function load(): Persisted {
  try {
    return { ...defaults, ...JSON.parse(localStorage.getItem(KEY) ?? '{}') };
  } catch {
    return { ...defaults };
  }
}

class SettingsStore {
  #data = $state<Persisted>(load());

  get theme() { return this.#data.theme; }
  set theme(v: ThemeChoice) { this.#data.theme = v; this.#save(); applyTheme(v); }

  get autoUpdate() { return this.#data.autoUpdate; }
  set autoUpdate(v: boolean) { this.#data.autoUpdate = v; this.#save(); }

  get onboarded() { return this.#data.onboarded; }
  set onboarded(v: boolean) { this.#data.onboarded = v; this.#save(); }

  get selection() { return this.#data.selection; }
  set selection(v: string[]) { this.#data.selection = v; this.#save(); }

  get startPage() { return this.#data.startPage; }
  set startPage(v: PageId) { this.#data.startPage = v; this.#save(); }

  get hiddenPages() { return this.#data.hiddenPages; }
  isHidden(p: PageId) { return !ALWAYS_ON.includes(p) && this.#data.hiddenPages.includes(p); }
  setPageVisible(p: PageId, visible: boolean) {
    if (ALWAYS_ON.includes(p)) return;
    const set = new Set(this.#data.hiddenPages);
    if (visible) set.delete(p); else set.add(p);
    this.#data.hiddenPages = [...set];
    if (!visible && this.#data.startPage === p) this.#data.startPage = 'home';
    this.#save();
  }

  get lastTask() { return this.#data.lastTask; }
  set lastTask(v) { this.#data.lastTask = v; this.#save(); }

  get backupFolder() { return this.#data.backupFolder ?? ''; }
  set backupFolder(v: string) { this.#data.backupFolder = v; this.#save(); }

  get addons() { return this.#data.addons ?? []; }
  hasAddon(id: string) { return (this.#data.addons ?? []).includes(id); }
  setAddon(id: string, installed: boolean) {
    const set = new Set(this.#data.addons ?? []);
    if (installed) set.add(id); else set.delete(id);
    this.#data.addons = [...set];
    this.#save();
  }

  #save() {
    try { localStorage.setItem(KEY, JSON.stringify(this.#data)); } catch { /* storage full / disabled */ }
  }
}

export function applyTheme(choice: ThemeChoice) {
  const dark = choice === 'dark' || (choice === 'system' && window.matchMedia('(prefers-color-scheme: dark)').matches);
  document.documentElement.dataset.theme = dark ? 'dark' : 'light';
}

export const settings = new SettingsStore();
