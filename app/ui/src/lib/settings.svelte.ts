export type ThemeChoice = 'system' | 'dark' | 'light';

interface Persisted {
  theme: ThemeChoice;
  autoUpdate: boolean;
  onboarded: boolean;
  selection: string[];
  lastTask?: { label: string; result: string; at: string };
}

const KEY = 'nexorakit.settings.v1';
const defaults: Persisted = { theme: 'system', autoUpdate: true, onboarded: false, selection: [] };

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

  get lastTask() { return this.#data.lastTask; }
  set lastTask(v) { this.#data.lastTask = v; this.#save(); }

  #save() {
    try { localStorage.setItem(KEY, JSON.stringify(this.#data)); } catch { /* storage full / disabled */ }
  }
}

export function applyTheme(choice: ThemeChoice) {
  const dark = choice === 'dark' || (choice === 'system' && window.matchMedia('(prefers-color-scheme: dark)').matches);
  document.documentElement.dataset.theme = dark ? 'dark' : 'light';
}

export const settings = new SettingsStore();
