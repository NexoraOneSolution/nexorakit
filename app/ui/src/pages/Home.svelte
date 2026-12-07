<script lang="ts">
  import { onMount } from 'svelte';
  import CompanyCard from '../components/CompanyCard.svelte';
  import Icon from '../components/Icon.svelte';
  import { fmtBytes, fmtVersion, pct } from '../lib/format';
  import { catalog } from '../lib/catalog.svelte';
  import { engine } from '../lib/engine.svelte';
  import { monitor } from '../lib/monitor.svelte';
  import { settings } from '../lib/settings.svelte';
  import { updater } from '../lib/updater.svelte';
  import type { PageId, PlatformInfo } from '../lib/types';

  let { platform, osLabel, go, openWizard, updateAll, cleanup }: {
    platform: PlatformInfo; osLabel: string; go: (p: PageId) => void; openWizard: () => void; updateAll: () => void; cleanup: () => void;
  } = $props();

  onMount(() => monitor.start({ light: true, intervalMs: 3000 }));

  const s = $derived(monitor.snap);
  const b = $derived(monitor.battery);
  const memPct = $derived(s ? pct(s.mem_used, s.mem_total) : 0);

  const greeting = (() => {
    const h = new Date().getHours();
    return h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening';
  })();

  const last = $derived(settings.lastTask);
  function ago(iso: string) {
    const m = Math.round((Date.now() - new Date(iso).getTime()) / 60000);
    if (m < 1) return 'just now';
    if (m < 60) return `${m} min ago`;
    const h = Math.round(m / 60);
    return h < 24 ? `${h} h ago` : `${Math.round(h / 24)} d ago`;
  }
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>{greeting}</h1>
      <p class="muted">Everything your PC needs, from one place.</p>
    </div>
  </header>

  <button class="hero" onclick={openWizard}>
    <span class="hi"><Icon name="sparkles" size={26} /></span>
    <span class="ht">
      <b>Set up this PC</b>
      <span>Tell us what you use it for and install all your apps in one go.</span>
    </span>
    <span class="go"><Icon name="arrowRight" size={20} /></span>
  </button>

  <div class="tiles">
    <button class="tile" onclick={() => go('install')}>
      <Icon name="download" size={22} />
      <b>Install apps</b>
      <span class="muted small">{catalog.apps.length} free apps from official sources</span>
    </button>
    <button class="tile" onclick={updateAll} disabled={engine.running}>
      <Icon name="refresh" size={22} />
      <b>Update everything</b>
      <span class="muted small">Bring all installed apps up to date</span>
    </button>
    {#if platform.os === 'windows' || platform.os === 'linux' || platform.os === 'macos'}
      <button class="tile" onclick={cleanup} disabled={engine.running}>
        <Icon name="trash" size={22} />
        <b>Free up space</b>
        <span class="muted small">Clear temp files and caches safely</span>
      </button>
    {/if}
    <button class="tile" onclick={() => go('maintenance')}>
      <Icon name="wrench" size={22} />
      <b>Repair &amp; clean</b>
      <span class="muted small">Fix problems, reports and cleanup</span>
    </button>
    {#if platform.os === 'windows'}
      <button class="tile" onclick={() => go('dashboard')}>
        <Icon name="cpu" size={22} />
        <b>Dashboard &amp; power</b>
        <span class="muted small">Live CPU, RAM, battery &amp; power modes</span>
      </button>
      <button class="tile" onclick={() => go('health')}>
        <Icon name="shield" size={22} />
        <b>PC Health &amp; security</b>
        <span class="muted small">Health score, Defender &amp; audit</span>
      </button>
      <button class="tile" onclick={() => go('debloat')}>
        <Icon name="lock" size={22} />
        <b>Debloat &amp; privacy</b>
        <span class="muted small">Remove bloatware &amp; telemetry</span>
      </button>
      <button class="tile" onclick={() => go('drivers')}>
        <Icon name="package" size={22} />
        <b>Drivers</b>
        <span class="muted small">Scan &amp; install official driver updates</span>
      </button>
      <button class="tile" onclick={() => go('backup')}>
        <Icon name="shield" size={22} />
        <b>Backup &amp; restore</b>
        <span class="muted small">Wi-Fi, drivers, migration &amp; settings</span>
      </button>
      <button class="tile" onclick={() => go('usb')}>
        <Icon name="rocket" size={22} />
        <b>USB maker</b>
        <span class="muted small">Create bootable OS USB drives</span>
      </button>
    {/if}
  </div>

  <div class="row2">
    <section class="card">
      <h3><Icon name="monitor" size={16} /> This PC</h3>
      <dl>
        <dt>System</dt><dd>{osLabel} ({platform.arch})</dd>
        {#if s}
          <dt>CPU</dt><dd>{Math.round(s.cpu)}% {s.cpu_name ? `· ${s.cpu_name}` : ''}</dd>
          <dt>Memory</dt><dd>{memPct}% · {fmtBytes(s.mem_used)} / {fmtBytes(s.mem_total)}</dd>
        {/if}
        {#if b?.present}
          <dt>Battery</dt><dd>{Math.round(b.percent)}% · {b.state}{b.cycles != null ? ` · ${b.cycles} cycles` : ''}</dd>
        {/if}
        <dt>NexoraOne Kit</dt><dd>{fmtVersion(platform.version)}
          {#if updater.phase === 'available'}<button class="link small" onclick={() => go('updates')}>· {updater.version} available</button>{/if}
        </dd>
      </dl>
    </section>
    <section class="card">
      <h3><Icon name="info" size={16} /> Last activity</h3>
      {#if last}
        <p class="la"><span class="dotc {last.result}"></span><b>{last.label}</b> <span class="muted">· {last.result === 'ok' ? 'completed' : last.result} · {ago(last.at)}</span></p>
      {:else}
        <p class="muted">Nothing yet. Start by setting up this PC.</p>
      {/if}
    </section>
  </div>
  <div class="company-slot"><CompanyCard compact /></div>
</div>

<style>
  .hero {
    display: flex; align-items: center; gap: 16px; width: 100%; padding: 20px 22px; margin-bottom: 14px; text-align: left; cursor: pointer;
    border: 0; border-radius: var(--r-xl); color: #fff; font: inherit;
    background: radial-gradient(130% 160% at 100% 0%, #FF3400 0%, #B32400 38%, #141416 78%);
    box-shadow: 0 12px 32px color-mix(in srgb, #FF3400 28%, transparent); transition: transform var(--t-fast), box-shadow var(--t-fast);
  }
  .hero:hover { transform: translateY(-1px); box-shadow: 0 16px 40px color-mix(in srgb, #FF3400 38%, transparent); }
  .hero:active { transform: translateY(0) scale(0.995); }
  .hi { width: 52px; height: 52px; border-radius: 14px; display: grid; place-items: center; background: rgb(255 255 255 / 0.18); flex: none; }
  .ht { display: grid; gap: 2px; }
  .ht b { font-size: 18px; }
  .ht span { opacity: 0.9; font-size: 14px; }
  .go { margin-left: auto; width: 40px; height: 40px; border-radius: 50%; display: grid; place-items: center; background: rgb(255 255 255 / 0.18); }
  .tiles { display: grid; grid-template-columns: repeat(auto-fill, minmax(200px, 1fr)); gap: 10px; margin-bottom: 14px; }
  .tile { display: grid; gap: 6px; justify-items: start; text-align: left; padding: 16px; border-radius: var(--r-lg); border: 1px solid var(--border); background: var(--surface); color: var(--text); font: inherit; cursor: pointer; transition: border-color var(--t-fast), background var(--t-fast), transform var(--t-fast); }
  .tile :global(.icon) { color: var(--accent); margin-bottom: 4px; }
  .tile:hover:not(:disabled) { border-color: var(--border-strong); background: var(--surface-2); }
  .tile:active:not(:disabled) { transform: scale(0.985); }
  .tile:disabled { opacity: 0.55; cursor: not-allowed; }
  .row2 { display: grid; grid-template-columns: repeat(auto-fit, minmax(300px, 1fr)); gap: 10px; }
  h3 { display: flex; align-items: center; gap: 8px; margin: 0 0 10px; font-size: 14px; }
  dl { display: grid; grid-template-columns: 110px 1fr; gap: 6px 12px; margin: 0; font-size: 14px; }
  dt { color: var(--muted); }
  dd { margin: 0; }
  .la { display: flex; align-items: center; gap: 8px; margin: 0; flex-wrap: wrap; }
  .dotc { width: 8px; height: 8px; border-radius: 50%; background: var(--warning); }
  .dotc.ok { background: var(--success); }
  .dotc.failed { background: var(--danger); }
  .company-slot { margin-top: 14px; }
</style>
