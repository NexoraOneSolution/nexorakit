import { invoke } from '@tauri-apps/api/core';
import { inTauri } from './tauri';

export interface Snapshot {
  cpu: number;
  cores: number[];
  cpu_name: string;
  cpu_mhz: number;
  mem_total: number;
  mem_used: number;
  swap_total: number;
  swap_used: number;
  net_rx_per_sec: number;
  net_tx_per_sec: number;
  temp_c: number | null;
  uptime_secs: number;
  disks: { name: string; mount: string; total: number; available: number; kind: string }[];
  processes: { name: string; cpu: number; memory: number }[];
}

export interface BatteryInfo {
  present: boolean;
  percent: number;
  health: number | null;
  state: string;
  cycles: number | null;
  energy_wh: number;
  full_wh: number;
  design_wh: number;
  rate_w: number;
  time_to_empty_secs: number | null;
  time_to_full_secs: number | null;
  vendor: string | null;
  model: string | null;
}

const HISTORY = 40;

/** Browser preview: plausible moving numbers so the layout can be reviewed without the app. */
function fakeSnapshot(prev: Snapshot | null): Snapshot {
  const j = (v: number, d: number, lo = 0, hi = 100) => Math.min(hi, Math.max(lo, v + (Math.random() - 0.5) * d));
  const cpu = j(prev?.cpu ?? 18, 14, 2, 96);
  return {
    cpu, cores: Array.from({ length: 12 }, (_, i) => j(prev?.cores[i] ?? cpu, 30, 0, 100)), cpu_name: 'Preview CPU', cpu_mhz: 3200,
    mem_total: 16 * 1024 ** 3, mem_used: j(prev?.mem_used ?? 7.2 * 1024 ** 3, 2e8, 1e9, 15e9), swap_total: 4 * 1024 ** 3, swap_used: 0.6 * 1024 ** 3,
    net_rx_per_sec: Math.abs(j(prev?.net_rx_per_sec ?? 4e5, 6e5, 0, 5e6)), net_tx_per_sec: Math.abs(j(prev?.net_tx_per_sec ?? 6e4, 1e5, 0, 1e6)),
    temp_c: j(prev?.temp_c ?? 52, 4, 35, 90), uptime_secs: (prev?.uptime_secs ?? 18000) + 1.5,
    disks: [{ name: 'Windows', mount: 'C:\\', total: 476e9, available: 152e9, kind: 'SSD' }, { name: 'Data', mount: 'D:\\', total: 1e12, available: 610e9, kind: 'HDD' }],
    processes: [{ name: 'chrome.exe', cpu: 6.2, memory: 1.2e9 }, { name: 'Code.exe', cpu: 3.1, memory: 8e8 }, { name: 'explorer.exe', cpu: 0.8, memory: 1.6e8 }]
  };
}

/**
 * Polls live system stats from Rust while at least one view is subscribed.
 * `light` (mini monitor) skips processes and disks to stay well under 1% CPU.
 */
class MonitorStore {
  snap = $state<Snapshot | null>(null);
  battery = $state<BatteryInfo | null>(null);
  cpuHistory = $state<number[]>([]);
  rxHistory = $state<number[]>([]);
  txHistory = $state<number[]>([]);
  error = $state('');
  #timer: ReturnType<typeof setInterval> | null = null;
  #subs = 0;
  #light = false;
  #tick = 0;

  start(opts: { light?: boolean; intervalMs?: number } = {}) {
    this.#subs++;
    this.#light = !!opts.light;
    if (this.#timer) return () => this.#stop();
    const run = () => this.#poll();
    run();
    this.#timer = setInterval(run, opts.intervalMs ?? 1500);
    return () => this.#stop();
  }

  #stop() {
    this.#subs = Math.max(0, this.#subs - 1);
    if (this.#subs === 0 && this.#timer) { clearInterval(this.#timer); this.#timer = null; }
  }

  async #poll() {
    try {
      const s = inTauri ? await invoke<Snapshot>('system_snapshot', { light: this.#light }) : fakeSnapshot(this.snap);
      this.snap = s;
      this.cpuHistory = [...this.cpuHistory, s.cpu].slice(-HISTORY);
      this.rxHistory = [...this.rxHistory, s.net_rx_per_sec].slice(-HISTORY);
      this.txHistory = [...this.txHistory, s.net_tx_per_sec].slice(-HISTORY);
      // Battery changes slowly: refresh every ~15 s.
      if (this.#tick++ % 10 === 0) {
        this.battery = inTauri
          ? await invoke<BatteryInfo>('battery_info')
          : { present: true, percent: 78, health: 91, state: 'Discharging', cycles: 212, energy_wh: 41, full_wh: 52.4, design_wh: 57.5, rate_w: 9.8, time_to_empty_secs: 15100, time_to_full_secs: null, vendor: 'Preview', model: 'Battery' };
      }
      this.error = '';
    } catch (e) {
      this.error = String(e);
    }
  }
}

export const monitor = new MonitorStore();

/** Opens or closes the mini monitor, at the spot the user last dragged it to. Returns true when open. */
export async function toggleMiniMonitor(): Promise<boolean> {
  let pos: { x?: number; y?: number } = {};
  try { pos = JSON.parse(localStorage.getItem('nk.mm.pos') ?? '{}'); } catch { /* ignore */ }
  const ok = (v: unknown) => (typeof v === 'number' && Number.isFinite(v) ? Math.round(v) : null);
  return invoke<boolean>('toggle_mini_monitor', { x: ok(pos.x), y: ok(pos.y) });
}
