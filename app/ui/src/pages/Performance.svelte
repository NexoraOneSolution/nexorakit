<script lang="ts">
  import Icon from '../components/Icon.svelte';
  import TweakList from '../components/TweakList.svelte';
  import { engine } from '../lib/engine.svelte';
  import { useQuery } from '../lib/loader.svelte';
  import type { TweakItem } from '../lib/types';

  interface TweakGroups { performance: TweakItem[] }
  interface StartupApp { name: string; scope: string; command: string; enabled: boolean }

  const tweaks = useQuery<TweakGroups>('tweaks.list');
  const startup = useQuery<StartupApp[]>('startup.list');
  const power = useQuery<{ plan: string }>('power.current');
  $effect(() => { engine.finishedCount; tweaks.load(); startup.load(); power.load(); desired = {}; });

  let desired = $state<Record<string, boolean>>({});
  let plan = $state<'Saver' | 'Balanced' | 'High' | 'Ultimate' | ''>('');
  let dns = $state('Cloudflare');
  let pauseDays = $state(7);

  $effect(() => {
    if (power.error) {
      plan = '';
      return;
    }
    const active = power.data?.plan;
    if (active === 'Saver' || active === 'Balanced' || active === 'High' || active === 'Ultimate') plan = active;
    else if (active === 'Custom') plan = '';
  });

  const plans = [
    { id: 'Saver', label: 'Power saver', hint: 'Longest battery life' },
    { id: 'Balanced', label: 'Balanced', hint: 'Best for laptops and everyday use' },
    { id: 'High', label: 'High performance', hint: 'Faster, uses more power' },
    { id: 'Ultimate', label: 'Ultimate', hint: 'Maximum speed for desktops and gaming' }
  ] as const;
  const dnsOptions = [
    { id: 'Automatic', label: 'Automatic (from your router)' },
    { id: 'Cloudflare', label: 'Cloudflare 1.1.1.1 · fast & private' },
    { id: 'Google', label: 'Google 8.8.8.8' },
    { id: 'Quad9', label: 'Quad9 9.9.9.9 · blocks malicious sites' },
    { id: 'AdGuard', label: 'AdGuard · blocks ads & trackers' }
  ];

  const pending = $derived(Object.keys(desired).length);
  function applyTweaks() {
    const apply = Object.entries(desired).filter(([, v]) => v).map(([k]) => k);
    const undo = Object.entries(desired).filter(([, v]) => !v).map(([k]) => k);
    const name = (id: string) => tweaks.data?.performance.find((t) => t.id === id)?.name ?? id;
    engine.startTool('tweaks.set', { apply, undo }, 'Applying performance changes', [...apply, ...undo].map((id) => ({ id, name: name(id) })));
  }
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>Performance</h1>
      <p class="muted">Make Windows faster to start and quicker to use.</p>
    </div>
  </header>

  <section class="card">
    <h3><Icon name="rocket" size={16} /> Power plan</h3>
    {#if power.error}
      <p class="err">Could not read the active power plan: {power.error}</p>
    {:else if power.data?.plan && !power.loading}
      <p class="muted small">Active plan: <b>{power.data.plan === 'High' ? 'High performance' : power.data.plan}</b></p>
    {:else}
      <p class="muted small">Reading the active Windows power plan…</p>
    {/if}
    <div class="plans" role="radiogroup" aria-label="Power plan">
      {#each plans as p (p.id)}
        <button role="radio" aria-checked={plan === p.id} class:on={plan === p.id} onclick={() => (plan = p.id)}>
          <b>{p.label}{#if !power.loading && !power.error && power.data?.plan === p.id}<span class="active-plan">Active</span>{/if}</b><span class="muted small">{p.hint}</span>
        </button>
      {/each}
    </div>
    <button class="btn" disabled={engine.running || !plan} onclick={() => plan && engine.startTool('power.plan', { plan }, `Switching to ${plan} power plan`)}>Use this plan</button>
  </section>

  <section class="card">
    <h3><Icon name="sparkles" size={16} /> Speed tweaks</h3>
    {#if tweaks.data}
      <TweakList items={tweaks.data.performance} bind:desired />
      {#if pending}
        <div class="inline-apply">
          <span class="muted small">{pending} {pending === 1 ? 'change' : 'changes'} ready</span>
          <button class="btn ghost sm" onclick={() => (desired = {})}>Reset</button>
          <button class="btn primary sm" disabled={engine.running} onclick={applyTweaks}>Apply</button>
        </div>
      {/if}
    {:else if tweaks.error}<p class="err">{tweaks.error}</p>{:else}<div class="sk"></div><div class="sk"></div>{/if}
  </section>

  <section class="card">
    <h3><Icon name="monitor" size={16} /> Startup apps</h3>
    <p class="muted small hint">Apps that start with Windows slow down sign-in. Disabling one only stops it starting automatically. It stays installed, and “Undo all changes” on the Debloat & privacy page turns it back on.</p>
    {#if startup.data}
      {#if startup.data.length === 0}<p class="muted">No startup apps found.</p>{/if}
      <ul class="startup">
        {#each startup.data as s (s.name + s.scope)}
          <li>
            <span class="avatar">{(s.name.match(/[A-Za-z0-9]/)?.[0] ?? '?').toUpperCase()}</span>
            <div class="meta"><b>{s.name}</b><span class="muted small" title={s.command}>{s.scope} · {s.command}</span></div>
            {#if s.enabled}
              <button class="btn sm" disabled={engine.running} onclick={() => engine.startTool('startup.disable', { name: s.name }, `Disabling ${s.name} at startup`)}>Disable</button>
            {:else}<span class="muted small">Disabled</span>{/if}
          </li>
        {/each}
      </ul>
    {:else if startup.error}<p class="err">{startup.error}</p>{:else}<div class="sk"></div><div class="sk"></div>{/if}
  </section>

  <div class="cols">
    <section class="card">
      <h3><Icon name="globe" size={16} /> DNS</h3>
      <p class="muted small hint">Faster, more private name lookups for every network adapter.</p>
      <select bind:value={dns} aria-label="DNS provider">
        {#each dnsOptions as d (d.id)}<option value={d.id}>{d.label}</option>{/each}
      </select>
      <button class="btn" disabled={engine.running} onclick={() => engine.startTool('dns.set', { preset: dns }, `Setting DNS to ${dns}`)}>Apply DNS</button>
    </section>

    <section class="card">
      <h3><Icon name="refresh" size={16} /> Windows Update</h3>
      <p class="muted small hint">Pause updates during important work. Security updates resume automatically afterwards.</p>
      <div class="inline">
        <select bind:value={pauseDays} aria-label="Pause length">
          {#each [1, 3, 7, 14, 35] as d (d)}<option value={d}>{d} {d === 1 ? 'day' : 'days'}</option>{/each}
        </select>
        <button class="btn" disabled={engine.running} onclick={() => engine.startTool('wu.pause', { days: pauseDays }, `Pausing Windows Update for ${pauseDays} days`)}>Pause</button>
        <button class="btn ghost" disabled={engine.running} onclick={() => engine.startTool('wu.resume', {}, 'Resuming Windows Update')}>Resume</button>
      </div>
    </section>

    <section class="card">
      <h3><Icon name="wrench" size={16} /> Weekly maintenance</h3>
      <p class="muted small hint">Runs a cleanup and health check every Sunday at 03:00, even when nobody is signed in.</p>
      <button class="btn" disabled={engine.running} onclick={() => engine.startTool('maintenance.schedule', {}, 'Scheduling weekly maintenance')}>Turn on</button>
    </section>
  </div>
</div>

<style>
  h3 { display: flex; align-items: center; gap: 8px; margin: 0 0 10px; font-size: 15px; }
  .hint { margin: -4px 0 10px; line-height: 1.45; }
  .err { color: var(--danger); }
  .plans { display: grid; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); gap: 8px; margin-bottom: 12px; }
  .plans button { display: grid; gap: 2px; text-align: left; padding: 12px 14px; border-radius: var(--r-md); border: 1.5px solid var(--border); background: var(--surface); color: var(--text); font: inherit; cursor: pointer; transition: all var(--t-fast); }
  .plans button:hover { border-color: var(--border-strong); }
  .plans button.on { border-color: var(--accent); background: color-mix(in srgb, var(--accent) 9%, var(--surface)); }
  .active-plan { margin-left: 8px; color: var(--success); font-size: 11px; font-weight: 600; }
  .inline-apply { display: flex; align-items: center; justify-content: flex-end; gap: 8px; margin-top: 10px; }
  .startup { list-style: none; margin: 0; padding: 0; display: grid; }
  .startup li { display: flex; align-items: center; gap: 12px; padding: 10px 0; border-bottom: 1px solid var(--border); }
  .startup li:last-child { border-bottom: 0; }
  .avatar { width: 32px; height: 32px; border-radius: 9px; display: grid; place-items: center; background: var(--surface-2); color: var(--accent); font-weight: 700; flex: none; }
  .meta { flex: 1; min-width: 0; display: grid; }
  .meta span { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .cols { display: grid; grid-template-columns: repeat(auto-fit, minmax(300px, 1fr)); gap: 10px; }
  .cols .card { margin: 0; display: grid; align-content: start; gap: 8px; justify-items: start; }
  .inline { display: flex; gap: 8px; flex-wrap: wrap; }
  select { height: 36px; padding: 0 10px; border-radius: var(--r-md); border: 1px solid var(--border-strong); background: var(--surface); color: var(--text); font: inherit; font-size: 13px; max-width: 100%; }
  .sk { height: 40px; border-radius: var(--r-sm); background: var(--surface-2); margin-bottom: 8px; animation: pulse 1.2s ease-in-out infinite; }
  @keyframes pulse { 50% { opacity: 0.5; } }
</style>
