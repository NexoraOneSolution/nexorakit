<script lang="ts">
  import Icon from '../components/Icon.svelte';
  import { engine } from '../lib/engine.svelte';
  import { useQuery } from '../lib/loader.svelte';
  import { openExternal } from '../lib/tauri';

  interface Overview {
    health: { Score: number; FreeDiskGB: number; TempMB: number; DefenderOK: boolean; FirewallOK: boolean; StartupCount: number; Issues: { Id: string; Severity: string; Message: string }[] };
    security: { Check: string; Status: string; Details: string }[];
    hardware: { Hardware: string; Tool: string; WingetId?: string; Url?: string }[];
  }

  const q = useQuery<Overview>('health.overview');
  $effect(() => { engine.finishedCount; q.load(); });

  const score = $derived(q.data?.health.Score ?? 0);
  const tone = $derived(score >= 85 ? 'good' : score >= 60 ? 'ok' : 'bad');
  const circ = 2 * Math.PI * 52;
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>PC health</h1>
      <p class="muted">A quick check-up of storage, security and startup load, with safe one-click fixes.</p>
    </div>
    <button class="btn ghost" onclick={() => q.load(true)} disabled={q.loading}><Icon name="refresh" size={16} /> Re-check</button>
  </header>

  {#if q.error}
    <div class="card err"><Icon name="alert" size={18} /> {q.error}</div>
  {:else}
    <section class="card hero">
      <div class="ring {tone}" class:loading={q.loading}>
        <svg viewBox="0 0 120 120" width="132" height="132" aria-hidden="true">
          <circle cx="60" cy="60" r="52" class="bg" />
          <circle cx="60" cy="60" r="52" class="fg" stroke-dasharray={circ} stroke-dashoffset={circ * (1 - score / 100)} />
        </svg>
        <div class="val">{#if q.loading && !q.data}<span class="spinner"></span>{:else}<b>{score}</b><span class="muted small">/ 100</span>{/if}</div>
      </div>
      <div class="sum">
        <h2>{q.loading && !q.data ? 'Checking your PC…' : tone === 'good' ? 'Your PC is in good shape' : tone === 'ok' ? 'A few things need attention' : 'Your PC needs attention'}</h2>
        {#if q.data}
          <div class="stats">
            <span><Icon name="package" size={14} /> {q.data.health.FreeDiskGB} GB free</span>
            <span><Icon name="trash" size={14} /> {q.data.health.TempMB} MB temp files</span>
            <span><Icon name="rocket" size={14} /> {q.data.health.StartupCount} startup apps</span>
          </div>
          {#if q.data.health.Issues?.length}
            <ul class="issues">
              {#each q.data.health.Issues as i (i.Id)}<li class={i.Severity.toLowerCase()}><span class="dot"></span>{i.Message}</li>{/each}
            </ul>
          {/if}
        {/if}
        <button class="btn primary" disabled={engine.running || !q.data} onclick={() => engine.startTool('health.fixall', {}, 'Fixing safe issues')}>
          <Icon name="sparkles" size={16} /> Fix safe issues
        </button>
        <p class="muted small">Cleans temp files and turns Defender real-time protection and the firewall back on if they are off.</p>
      </div>
    </section>

    <div class="cols">
      <section class="card">
        <h3><Icon name="shield" size={16} /> Security</h3>
        {#if q.data}
          <ul class="checks">
            {#each q.data.security as c (c.Check)}
              <li><span class="pill {c.Status.toLowerCase()}">{c.Status === 'Green' ? 'OK' : c.Status === 'Red' ? 'Risk' : 'Check'}</span><b>{c.Check}</b><span class="muted small">{c.Details}</span></li>
            {/each}
          </ul>
        {:else}<div class="sk"></div><div class="sk"></div><div class="sk"></div>{/if}
      </section>

      <section class="card">
        <h3><Icon name="cpu" size={16} /> Recommended for your hardware</h3>
        {#if q.data && q.data.hardware.length}
          <ul class="checks">
            {#each q.data.hardware as h (h.Tool)}
              <li><span class="pill green">{h.Hardware}</span><b>{h.Tool}</b>
                {#if h.Url}<button class="link small" onclick={() => openExternal(h.Url!)}>Official site <Icon name="external" size={12} /></button>{/if}</li>
            {/each}
          </ul>
          <p class="muted small">Official driver and update tools from your hardware makers.</p>
        {:else if q.data}
          <p class="muted">No extra tools needed for this hardware.</p>
        {:else}<div class="sk"></div><div class="sk"></div>{/if}
      </section>
    </div>
  {/if}
</div>

<style>
  .err { display: flex; gap: 8px; align-items: center; color: var(--danger); }
  .hero { display: flex; gap: 28px; align-items: center; padding: 24px; }
  .ring { position: relative; width: 132px; height: 132px; flex: none; }
  .ring svg { transform: rotate(-90deg); }
  .ring .bg { fill: none; stroke: var(--surface-2); stroke-width: 10; }
  .ring .fg { fill: none; stroke-width: 10; stroke-linecap: round; transition: stroke-dashoffset 900ms cubic-bezier(.2,.8,.2,1), stroke var(--t-med); }
  .ring.good .fg { stroke: var(--success); }
  .ring.ok .fg { stroke: var(--warning); }
  .ring.bad .fg { stroke: var(--danger); }
  .ring.loading .fg { opacity: 0.5; }
  .val { position: absolute; inset: 0; display: grid; place-content: center; text-align: center; }
  .val b { font-size: 34px; line-height: 1; letter-spacing: -0.02em; }
  .sum { display: grid; gap: 10px; justify-items: start; }
  .sum h2 { margin: 0; font-size: 20px; }
  .sum p { margin: 0; }
  .stats { display: flex; flex-wrap: wrap; gap: 8px; }
  .stats span { display: inline-flex; align-items: center; gap: 6px; padding: 4px 10px; border-radius: 999px; background: var(--surface-2); font-size: 12px; color: var(--text-2); }
  .issues { margin: 0; padding: 0; list-style: none; display: grid; gap: 4px; font-size: 13px; }
  .issues li { display: flex; align-items: center; gap: 8px; }
  .issues .dot { width: 8px; height: 8px; border-radius: 50%; background: var(--warning); }
  .issues .red .dot { background: var(--danger); }
  .cols { display: grid; grid-template-columns: repeat(auto-fit, minmax(340px, 1fr)); gap: 10px; }
  h3 { display: flex; align-items: center; gap: 8px; margin: 0 0 12px; font-size: 15px; }
  .checks { list-style: none; margin: 0; padding: 0; display: grid; gap: 10px; }
  .checks li { display: grid; grid-template-columns: auto 1fr; column-gap: 10px; align-items: center; }
  .checks li > :nth-child(3) { grid-column: 2; justify-self: start; }
  .pill { grid-row: span 2; align-self: start; min-width: 52px; text-align: center; font-size: 11px; font-weight: 700; padding: 3px 8px; border-radius: 999px; background: color-mix(in srgb, var(--warning) 18%, transparent); color: var(--warning); }
  .pill.green { background: color-mix(in srgb, var(--success) 18%, transparent); color: var(--success); }
  .pill.red { background: color-mix(in srgb, var(--danger) 18%, transparent); color: var(--danger); }
  .sk { height: 34px; border-radius: var(--r-sm); background: var(--surface-2); margin-bottom: 8px; animation: pulse 1.2s ease-in-out infinite; }
  @keyframes pulse { 50% { opacity: 0.5; } }
</style>
