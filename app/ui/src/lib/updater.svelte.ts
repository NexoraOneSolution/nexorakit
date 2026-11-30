import { inTauri } from './tauri';
import { toasts } from './toasts.svelte';
import type { Update } from '@tauri-apps/plugin-updater';

type Phase = 'idle' | 'checking' | 'available' | 'downloading' | 'ready' | 'uptodate' | 'error';

/**
 * Over-the-air updates for the desktop app (signed with the NexoraOne Kit updater key;
 * the app refuses unsigned or tampered updates). The bundled engine and catalog
 * are part of the app, so they update together with it.
 */
class UpdaterStore {
  phase = $state<Phase>('idle');
  version = $state('');
  notes = $state('');
  downloaded = $state(0);
  total = $state(0);
  error = $state('');
  dismissed = $state(false);
  #update: Update | null = null;

  get percent() {
    return this.total > 0 ? Math.round((this.downloaded / this.total) * 100) : 0;
  }

  async check(silent = false) {
    if (!inTauri || this.phase === 'checking' || this.phase === 'downloading') return;
    this.phase = 'checking';
    this.error = '';
    try {
      const { check } = await import('@tauri-apps/plugin-updater');
      const update = await check();
      if (update) {
        this.#update = update;
        this.version = update.version;
        this.notes = update.body ?? '';
        this.phase = 'available';
        this.dismissed = false;
      } else {
        this.phase = 'uptodate';
        if (!silent) toasts.push('success', 'NexoraOne Kit is up to date');
      }
    } catch (e) {
      this.phase = silent ? 'idle' : 'error';
      this.error = String(e);
      if (!silent) toasts.push('error', 'Could not check for updates', String(e));
    }
  }

  async install() {
    if (!this.#update) return;
    this.phase = 'downloading';
    this.downloaded = 0;
    this.total = 0;
    try {
      await this.#update.downloadAndInstall((ev) => {
        if (ev.event === 'Started') this.total = ev.data.contentLength ?? 0;
        else if (ev.event === 'Progress') this.downloaded += ev.data.chunkLength;
      });
      this.phase = 'ready';
      const { relaunch } = await import('@tauri-apps/plugin-process');
      await relaunch();
    } catch (e) {
      this.phase = 'error';
      this.error = String(e);
      toasts.push('error', 'Update failed', String(e), 8000);
    }
  }
}

export const updater = new UpdaterStore();
