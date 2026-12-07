<script lang="ts">
  import { toggleMiniMonitor } from '../lib/monitor.svelte';
  import { invoke } from '@tauri-apps/api/core';
  import Icon from '../components/Icon.svelte';
  import Sparkline from '../components/Sparkline.svelte';
  import { monitor } from '../lib/monitor.svelte';
  import { engine } from '../lib/engine.svelte';
  import { useQuery } from '../lib/loader.svelte';
  import { inTauri } from '../lib/tauri';
  import { toasts } from '../lib/toasts.svelte';
  import { fmtBytes, fmtRate, fmtDuration, pct } from '../lib/format';

  let { os }: { os: string } = $props();

  $effect(() => monitor.start());

  const power = useQuery<{ plan: string }>('power.current');
  $effect(() => { engine.finishedCount; if (os === 'windows') power.load(); });

  async function toggleMini() {
    if (!inTauri) { toasts.push('info', 'The mini monitor opens in the desktop app'); return; }
    try {
      const open = await toggleMiniMonitor();
      toasts.push('info', open ? 'Mini monitor opened' : 'Mini monitor closed', undefined, 1500);
    } catch (error) {
      toasts.push('error', `Could not toggle the mini monitor: ${String(error)}`);
    }
  }

  const s = $derived(monitor.snap);
  const b = $derived(monitor.battery);
  const memPct = $derived(s ? pct(s.mem_used, s.mem_total) : 0);
  const modes = [
    { id: 'Saver', label: 'Power saver', icon: 'moon', hint: 'Longest battery' },
    { id: 'Balanced', label: 'Balanced', icon: 'monitor', hint: 'Everyday use' },
    { id: 'High', label: 'High', icon: 'rocket', hint: 'More speed' },
    { id: 'Ultimate', label: 'Ultimate', icon: 'sparkles', hint: 'Maximum, for desktops' }
  ];
  function tone(v: number) { return v >= 90 ? 'bad' : v >= 70 ? 'warn' : 'ok'; }
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>Dashboard</h1>
      <p class="muted">{s?.cpu_name || 'Live system overview'}{#if s} · up {fmtDuration(s.uptime_secs)}{/if}</p>
    </div>
    <button class="btn primary" onclick={toggleMini} aria-label="Toggle mini monitor" title="Open or close the always-on-top mini monitor (Ctrl+Shift+M)">
      <Icon name="monitor" size={16} /> Toggle mini monitor
    </button>
  </header>

  <div class="tiles">
    <section class="card tile">
      <div class="th"><span class="lbl"><Icon name="cpu" size={15} /> CPU</span><b class={tone(s?.cpu ?? 0)}>{Math.round(s?.cpu ?? 0)}%</b></div>
      <div class="chart"><Sparkline values={monitor.cpuHistory} max={100} /></div>
      {#if s?.cores.length}
        <div class="cores" title="Per-core load">
          {#each s.cores as c, i (i)}<span class="core" style="--v:{Math.max(4, c)}%" title="Core {i + 1}: {Math.round(c)}%"></span>{/each}
        </div>
      {/if}
    </section>

    <section class="card tile">
      <div class="th"><span class="lbl"><Icon name="package" size={15} /> Memory</span><b class={tone(memPct)}>{memPct}%</b></div>
      <div class="big">{fmtBytes(s?.mem_used)} <span class="muted">of {fmtBytes(s?.mem_total)}</span></div>
      <div class="bar"><span class={tone(memPct)} style="width:{memPct}%"></span></div>
      {#if s && s.swap_total}<p class="muted small">Swap {fmtBytes(s.swap_used)} of {fmtBytes(s.swap_total)}</p>{/if}
    </section>

    <section class="card tile">
      <div class="th"><span class="lbl"><Icon name="globe" size={15} /> Network</span></div>
      <div class="net">
        <span><Icon name="download" size={14} /> {fmtRate(s?.net_rx_per_sec ?? 0)}</span>
        <span class="up"><Icon name="chevronUp" size={14} /> {fmtRate(s?.net_tx_per_sec ?? 0)}</span>
      </div>
      <div class="chart"><Sparkline values={monitor.rxHistory} /></div>
    </section>

    <section class="card tile">
      <div class="th"><span class="lbl"><Icon name="alert" size={15} /> Temperature</span>
        <b class={s?.temp_c == null ? '' : s.temp_c >= 85 ? 'bad' : s.temp_c >= 70 ? 'warn' : 'ok'}>{s?.temp_c != null ? `${Math.round(s.temp_c)}°C` : '—'}</b></div>
      <p class="muted small">{s?.temp_c != null ? 'Hottest CPU sensor' : 'This PC does not report CPU temperature to apps.'}</p>
    </section>
  </div>

  <div class="cols">
    <section class="card">
      <h3><Icon name="sparkles" size={16} /> Power mode</h3>
      {#if os === 'windows'}
        <div class="modes" role="radiogroup" aria-label="Power mode">
          {#each modes as m (m.id)}
            {@const on = !power.loading && !power.error && power.data?.plan === m.id}
            <button role="radio" aria-checked={on} class:on disabled={engine.running} onclick={() => engine.startTool('power.plan', { plan: m.id }, `Switching to ${m.label}`)}>
              <Icon name={m.icon} size={18} /><b>{m.label}</b><span class="muted small">{m.hint}</span>
            </button>
          {/each}
        </div>
        {#if power.error}<p class="err small">Could not read the active power plan: {power.error}</p>
        {:else if !power.data || power.loading}<p class="muted small">Reading the active power plan…</p>{/if}
        {#if !power.loading && !power.error && power.data?.plan === 'Custom'}<p class="muted small">A custom power plan is active.</p>{/if}
      {:else}
        <p class="muted small">Change power modes in your system settings on {os === 'macos' ? 'macOS (Low Power Mode)' : 'Linux (power profiles)'}.</p>
      {/if}
    </section>

    <section class="card">
      <h3><Icon name="shield" size={16} /> Battery</h3>
      {#if !b}
        <div class="sk"></div>
      {:else if !b.present}
        <p class="muted">No battery. This PC runs on mains power.</p>
      {:else}
        <div class="batt">
          <div class="cell"><span style="width:{b.percent}%" class={b.percent < 20 ? 'bad' : b.percent < 40 ? 'warn' : 'ok'}></span></div>
          <b>{Math.round(b.percent)}%</b><span class="muted small">{b.state}</span>
        </div>
        <dl>
          <dt>Health</dt><dd class={b.health != null && b.health < 60 ? 'badt' : ''}>{b.health != null ? `${Math.round(b.health)}%` : '—'}</dd>
          <dt>Cycles</dt><dd>{b.cycles ?? '—'}</dd>
          <dt>Capacity</dt><dd>{b.full_wh.toFixed(1)} of {b.design_wh.toFixed(1)} Wh design</dd>
          <dt>{b.time_to_full_secs ? 'Full in' : 'Time left'}</dt><dd>{fmtDuration(b.time_to_full_secs ?? b.time_to_empty_secs)}</dd>
          <dt>Rate</dt><dd>{b.rate_w.toFixed(1)} W</dd>
        </dl>
        {#if os === 'windows'}<button class="link small" disabled={engine.running} onclick={() => engine.startTool('report.battery', {}, 'Creating battery report')}>Full battery report</button>{/if}
      {/if}
    </section>
  </div>

  <div class="cols">
    <section class="card">
      <h3><Icon name="file" size={16} /> Disks</h3>
      {#each s?.disks ?? [] as d (d.mount)}
        {@const used = pct(d.total - d.available, d.total)}
        <div class="disk">
          <div class="dh"><b>{d.mount}</b> <span class="muted small">{d.name} · {d.kind}</span><span class="spacer"></span><span class="small">{fmtBytes(d.available)} free of {fmtBytes(d.total)}</span></div>
          <div class="bar"><span class={tone(used)} style="width:{used}%"></span></div>
        </div>
      {:else}<div class="sk"></div>{/each}
    </section>

    <section class="card">
      <h3><Icon name="rocket" size={16} /> Busiest apps</h3>
      <ul class="procs">
        {#each s?.processes ?? [] as p (p.name)}
          <li><span class="pn">{p.name}</span><span class="muted small">{fmtBytes(p.memory)}</span><b>{p.cpu.toFixed(1)}%</b></li>
        {:else}<li class="muted">Measuring…</li>{/each}
      </ul>
    </section>
  </div>
</div>

<style>
  .tiles { display: grid; grid-template-columns: repeat(auto-fit, minmax(230px, 1fr)); gap: 10px; margin-bottom: 10px; }
  .tile { margin: 0; display: grid; gap: 8px; align-content: start; min-height: 150px; }
  .th { display: flex; align-items: center; justify-content: space-between; }
  .lbl { display: inline-flex; align-items: center; gap: 6px; color: var(--muted); font-size: 13px; font-weight: 600; }
  .th b { font-size: 24px; letter-spacing: -0.02em; font-variant-numeric: tabular-nums; }
  .ok { color: var(--success); } .warn { color: var(--warning); } .bad { color: var(--danger); }
  .chart { height: 44px; }
  .cores { display: grid; grid-template-columns: repeat(auto-fill, minmax(8px, 1fr)); gap: 3px; height: 26px; align-items: end; }
  .core { height: 100%; border-radius: 2px; background: linear-gradient(to top, var(--accent) var(--v), var(--surface-2) var(--v)); transition: background var(--t-med); }
  .big { font-size: 18px; font-weight: 600; font-variant-numeric: tabular-nums; }
  .big span { font-size: 13px; font-weight: 400; }
  .bar { height: 8px; border-radius: 6px; background: var(--surface-2); overflow: hidden; }
  .bar span { display: block; height: 100%; border-radius: 6px; background: var(--success); transition: width var(--t-slow) ease; }
  .bar span.warn { background: var(--warning); } .bar span.bad { background: var(--danger); }
  .net { display: flex; justify-content: space-between; font-weight: 600; font-variant-numeric: tabular-nums; }
  .net span { display: inline-flex; align-items: center; gap: 4px; }
  .net .up { color: var(--muted); }
  .cols { display: grid; grid-template-columns: repeat(auto-fit, minmax(340px, 1fr)); gap: 10px; margin-bottom: 10px; }
  .cols .card { margin: 0; }
  h3 { display: flex; align-items: center; gap: 8px; margin: 0 0 12px; font-size: 15px; }
  p { margin: 0; }
  .modes { display: grid; grid-template-columns: repeat(2, 1fr); gap: 8px; }
  .modes button { display: grid; grid-template-columns: auto 1fr; column-gap: 10px; align-items: center; text-align: left; padding: 12px; border-radius: var(--r-md); border: 1.5px solid var(--border); background: var(--surface); color: var(--text); font: inherit; cursor: pointer; transition: all var(--t-fast); }
  .modes button :global(.icon) { grid-row: span 2; color: var(--muted); }
  .modes button:hover:not(:disabled) { border-color: var(--border-strong); }
  .modes button.on { border-color: var(--accent); background: color-mix(in srgb, var(--accent) 9%, var(--surface)); }
  .modes button.on :global(.icon) { color: var(--accent); }
  .modes button:disabled { opacity: 0.6; cursor: not-allowed; }
  .err { color: var(--danger); }
  .batt { display: flex; align-items: center; gap: 12px; margin-bottom: 12px; }
  .cell { position: relative; width: 64px; height: 28px; border-radius: 6px; border: 2px solid var(--border-strong); padding: 2px; }
  .cell::after { content: ''; position: absolute; right: -6px; top: 8px; width: 4px; height: 8px; border-radius: 0 2px 2px 0; background: var(--border-strong); }
  .cell span { display: block; height: 100%; border-radius: 3px; background: var(--success); }
  .cell span.warn { background: var(--warning); } .cell span.bad { background: var(--danger); }
  .batt b { font-size: 22px; }
  dl { display: grid; grid-template-columns: 90px 1fr; gap: 6px 12px; margin: 0 0 8px; font-size: 13px; }
  dt { color: var(--muted); } dd { margin: 0; } .badt { color: var(--danger); font-weight: 600; }
  .disk { margin-bottom: 12px; }
  .dh { display: flex; align-items: baseline; gap: 8px; margin-bottom: 6px; }
  .spacer { flex: 1; }
  .procs { list-style: none; margin: 0; padding: 0; display: grid; gap: 8px; }
  .procs li { display: grid; grid-template-columns: 1fr auto 56px; gap: 10px; align-items: center; font-size: 13px; }
  .procs b { text-align: right; font-variant-numeric: tabular-nums; }
  .pn { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .sk { height: 40px; border-radius: var(--r-sm); background: var(--surface-2); animation: pulse 1.2s ease-in-out infinite; }
  @keyframes pulse { 50% { opacity: 0.5; } }
</style>
