import { invoke } from '@tauri-apps/api/core';
import { listen } from '@tauri-apps/api/event';
import { inTauri } from './tauri';
import { toasts } from './toasts.svelte';
import { settings } from './settings.svelte';
import type { EngineEvent, ItemState } from './types';

export interface QueueItem {
  id: string;
  name: string;
  state: ItemState;
  message: string;
}

export interface LogLine {
  at: string;
  level: 'info' | 'ok' | 'warn' | 'error';
  text: string;
}

function toItemState(status: string): ItemState {
  const s = status.toLowerCase();
  if (/(^ok$|success|installed|done|updated)/.test(s)) return 'done';
  if (/(skip|already)/.test(s)) return 'skipped';
  if (/(fail|error)/.test(s)) return 'failed';
  return 'working';
}

function levelOf(status: string): LogLine['level'] {
  const st = toItemState(status);
  return st === 'done' ? 'ok' : st === 'failed' ? 'error' : st === 'skipped' ? 'warn' : 'info';
}

class EngineStore {
  running = $state(false);
  label = $state('');
  progress = $state(0);
  queue = $state<QueueItem[]>([]);
  log = $state<LogLine[]>([]);
  result = $state<'ok' | 'failed' | 'cancelled' | null>(null);
  panelOpen = $state(false);
  /** File produced by the last task (e.g. a report), offered as "Show in folder". */
  outputPath = $state<string | null>(null);
  /** Payload from the last data event emitted by a streaming bridge action. */
  lastData = $state<{ step: string; value: Record<string, unknown> } | null>(null);
  /** Increments after every finished task so pages can refresh their data. */
  finishedCount = $state(0);
  #cancelled = false;
  #ready = false;
  #toolError = '';

  get counts() {
    const c = { done: 0, skipped: 0, failed: 0, total: this.queue.length };
    for (const q of this.queue) {
      if (q.state === 'done') c.done++;
      else if (q.state === 'skipped') c.skipped++;
      else if (q.state === 'failed') c.failed++;
    }
    return c;
  }

  async init() {
    if (this.#ready || !inTauri) return;
    this.#ready = true;
    this.running = await invoke<boolean>('is_engine_running').catch(() => false);
    await listen<EngineEvent>('engine-event', (e) => this.#onEvent(e.payload));
    await listen<EngineEvent>('engine-done', (e) => this.#onDone(e.payload));
  }

  /** Starts an engine task. `apps` lets the UI show the queue before the engine reports. */
  async start(action: string, arg: string | null, label: string, apps: { id: string; name: string }[] = []) {
    return this.#launch('engine', label, apps, () => invoke('run_engine_action', { action, arg }));
  }

  /** Starts a Windows tool from src/AppBridge.ps1 (arguments go over stdin, never the command line). */
  async startTool(tool: string, args: Record<string, unknown>, label: string, items: { id: string; name: string }[] = []) {
    return this.#launch('tool', label, items, () => invoke('run_tool', { tool, args }));
  }

  async #launch(_mode: 'engine' | 'tool', label: string, items: { id: string; name: string }[], call: () => Promise<unknown>) {
    if (this.running) {
      toasts.push('warning', 'A task is already running', 'Wait for it to finish or cancel it first.');
      return false;
    }
    this.label = label;
    this.progress = 0;
    this.result = null;
    this.outputPath = null;
    this.lastData = null;
    this.#cancelled = false;
    this.queue = items.map((a) => ({ id: a.id, name: a.name, state: 'queued' as ItemState, message: 'Waiting' }));
    this.log = [];
    this.#addLog('info', `${label} started`);
    this.panelOpen = true;

    if (!inTauri) {
      this.#addLog('warn', 'Preview mode: the engine only runs inside the desktop app.');
      this.result = 'failed';
      return false;
    }
    try {
      this.running = true;
      await call();
      return true;
    } catch (err) {
      this.running = false;
      this.result = 'failed';
      this.#addLog('error', String(err));
      toasts.push('error', `${label} could not start`, String(err));
      return false;
    }
  }

  async cancel() {
    if (!this.running) return;
    this.#cancelled = true;
    this.#addLog('warn', 'Cancelling...');
    await invoke('cancel_engine').catch((e) => this.#addLog('error', String(e)));
  }

  #onEvent(ev: EngineEvent) {
    if (typeof ev.progress === 'number' && ev.progress > this.progress) this.progress = Math.min(100, ev.progress);
    if (ev.type === 'data' && ev.data) this.lastData = { step: ev.step, value: ev.data };
    if (ev.data && typeof ev.data.path === 'string' && ev.data.path) this.outputPath = ev.data.path;
    if (ev.type === 'error') this.#toolError = ev.message;
    if (ev.appId) {
      const state = ev.type === 'result' ? toItemState(ev.status) : 'working';
      const idx = this.queue.findIndex((q) => q.id === ev.appId);
      if (idx >= 0) {
        this.queue[idx].state = state;
        this.queue[idx].message = ev.message;
      } else {
        this.queue.push({ id: ev.appId, name: ev.appId, state, message: ev.message });
      }
    }
    if (ev.message) this.#addLog(levelOf(ev.status), ev.message);
  }

  #onDone(ev: EngineEvent) {
    this.running = false;
    this.progress = 100;
    for (const q of this.queue) if (q.state === 'queued' || q.state === 'working') q.state = this.#cancelled ? 'skipped' : q.state === 'queued' ? 'skipped' : 'failed';
    const c = this.counts;
    if (this.#cancelled) {
      this.result = 'cancelled';
      toasts.push('warning', `${this.label} cancelled`);
    } else if (ev.status !== 'OK' || c.failed > 0) {
      this.result = 'failed';
      const detail = this.#toolError || (c.total ? `${c.failed} of ${c.total} failed. Open the task panel for details.` : ev.message);
      toasts.push('error', `${this.label} finished with problems`, detail, 8000);
    } else {
      this.result = 'ok';
      toasts.push('success', `${this.label} complete`, c.total ? `${c.done} installed, ${c.skipped} already up to date.` : undefined);
    }
    this.#addLog(this.result === 'ok' ? 'ok' : 'warn', `${this.label}: ${this.result}`);
    settings.lastTask = { label: this.label, result: this.result, at: new Date().toISOString() };
    this.#toolError = '';
    this.finishedCount++;
  }

  #addLog(level: LogLine['level'], text: string) {
    const at = new Date().toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', second: '2-digit' });
    this.log.push({ at, level, text });
    if (this.log.length > 500) this.log.splice(0, this.log.length - 500);
  }
}

export const engine = new EngineStore();
