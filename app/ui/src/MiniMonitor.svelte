<script lang="ts">
  import { onMount } from 'svelte';
  import { invoke } from '@tauri-apps/api/core';
  import { getCurrentWindow } from '@tauri-apps/api/window';
  import { monitor } from './lib/monitor.svelte';
  import { fmtRate, pct } from './lib/format';
  import { inTauri } from './lib/tauri';
  import Sparkline from './components/Sparkline.svelte';

  // Light polling: CPU, RAM, network and temperature only.
  onMount(() => {
    const stop = monitor.start({ light: true, intervalMs: 1500 });
    // Remember where the user put it; the main window passes this back when it opens it again.
    let unlisten: (() => void) | undefined;
    if (inTauri) {
      getCurrentWindow().onMoved(({ payload }) => {
        try { localStorage.setItem('nk.mm.pos', JSON.stringify({ x: Math.round(payload.x), y: Math.round(payload.y) })); } catch { /* ignore */ }
      }).then((u) => (unlisten = u)).catch(() => {});
    }
    const onKey = (e: KeyboardEvent) => { if (e.key === 'Escape') close(); };
    window.addEventListener('keydown', onKey);
    return () => { if (typeof stop === 'function') stop(); unlisten?.(); window.removeEventListener('keydown', onKey); };
  });

  let closeError = $state('');
  const s = $derived(monitor.snap);
  const mem = $derived(s ? pct(s.mem_used, s.mem_total) : 0);

  function drag(e: MouseEvent) {
    if (!inTauri || e.button !== 0 || (e.target as HTMLElement).closest('button')) return;
    // Called straight from mousedown (no await before it) so Windows starts the move.
    getCurrentWindow().startDragging().catch(() => {});
  }
  async function close() {
    if (!inTauri) return;
    closeError = '';
    try {
      await invoke<boolean>('close_mini_monitor');
    } catch {
      // Fall back to closing this window directly.
      try { await getCurrentWindow().close(); } catch (error) { closeError = `Could not close the mini monitor: ${String(error)}`; }
    }
  }
  const tone = (v: number) => (v >= 90 ? 'bad' : v >= 70 ? 'warn' : 'ok');
</script>

<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class="mm" onmousedown={drag} oncontextmenu={(e) => { e.preventDefault(); close(); }} title="Drag to move · Esc or right-click to close" data-tauri-drag-region>
  <div class="top" data-tauri-drag-region>
    <img src="/logo.png" alt="" width="14" height="14" /><span>NexoraOne Kit</span>
    <button onclick={close} aria-label="Close mini monitor" title="Close mini monitor">×</button>
  </div>
  {#if closeError}
    <div class="status error" role="alert">{closeError}</div>
  {:else if monitor.error}
    <div class="status error" role="status" title={monitor.error}>System metrics unavailable: {monitor.error}</div>
  {:else if !s}
    <div class="status" role="status">Waiting for system data…</div>
  {:else}
    <div class="row"><span>CPU</span><b class={tone(s.cpu)}>{Math.round(s.cpu)}%</b></div>
    <div class="spark"><Sparkline values={monitor.cpuHistory} max={100} height={26} color="#FF3400" /></div>
    <div class="row"><span>RAM</span><b class={tone(mem)}>{mem}%</b></div>
    <div class="row"><span>Temp</span><b>{s.temp_c != null ? `${Math.round(s.temp_c)}°C` : '—'}</b></div>
    <div class="row net"><span>↓ {fmtRate(s.net_rx_per_sec)}</span><span>↑ {fmtRate(s.net_tx_per_sec)}</span></div>
  {/if}
</div>

<style>
  :global(html.mm-view), :global(html.mm-view body) { background: #0c0c0e !important; overflow: hidden; margin: 0; }
  .mm {
    height: 100vh; box-sizing: border-box; padding: 8px 10px; display: grid; gap: 3px; align-content: start;
    background: #0c0c0e; color: #f2f2f2; border: 1px solid rgb(255 255 255 / 0.12); border-radius: 8px;
    font: 12px/1.3 'Segoe UI Variable Text', 'Segoe UI', system-ui, sans-serif; cursor: grab; user-select: none;
  }
  .top { display: flex; align-items: center; gap: 6px; font-size: 11px; font-weight: 600; color: #bdbdbd; margin-bottom: 2px; }
  .top img { border-radius: 3px; }
  .top button { margin-left: auto; width: 22px; height: 22px; border: 0; border-radius: 4px; background: rgb(255 255 255 / 0.08); color: #e5e5e5; font-size: 15px; line-height: 1; cursor: pointer; display: grid; place-items: center; }
  .top button:hover { background: rgb(255 255 255 / 0.1); color: #fff; }
  .top button:focus-visible { outline: 2px solid #ff5a3c; outline-offset: 2px; }
  .row { display: flex; justify-content: space-between; align-items: baseline; }
  .row span { color: #9a9a9a; }
  .row b { font-variant-numeric: tabular-nums; font-size: 13px; }
  .ok { color: #4ade80; } .warn { color: #fbbf24; } .bad { color: #ff5a3c; }
  .spark { height: 26px; }
  .net { font-variant-numeric: tabular-nums; font-size: 11px; margin-top: 2px; }
  .net span { color: #d4d4d4; }
  .status { max-height: 132px; overflow: auto; overflow-wrap: anywhere; color: #d4d4d4; font-size: 11px; }
  .status.error { color: #ff8a75; }
</style>
