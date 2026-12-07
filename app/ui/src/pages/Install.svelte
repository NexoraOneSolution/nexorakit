<script lang="ts">
  import Icon from '../components/Icon.svelte';
  import AppIcon from '../components/AppIcon.svelte';
  import AppPicker from '../components/AppPicker.svelte';
  import AppDetailsPanel from '../components/AppDetailsPanel.svelte';
  import { catalog } from '../lib/catalog.svelte';
  import { settings } from '../lib/settings.svelte';
  import { engine } from '../lib/engine.svelte';
  import { useQuery } from '../lib/loader.svelte';
  import type { CatalogApp } from '../lib/types';

  let { install }: { install: (ids: string[]) => void } = $props();
  let inspected = $state<CatalogApp | null>(null);
  type InstalledApp = { name: string; version: string; source: string; wingetId?: string | null; catalogId?: string | null };
  type AppUpdate = InstalledApp & { availableVersion?: string | null };

  let selected = $state<string[]>(settings.selection);
  let tab = $state<'store' | 'installed' | 'updates'>('store');
  const installed = useQuery<InstalledApp[]>('apps.installed');
  const updates = useQuery<AppUpdate[]>('apps.updates');
  let previousFinished = engine.finishedCount;
  $effect(() => {
    const finished = engine.finishedCount;
    if (finished !== previousFinished) {
      previousFinished = finished;
      installed.load();
      updates.load();
    }
  });
  $effect(() => { settings.selection = selected; });

  function loadTab(next: 'store' | 'installed' | 'updates') {
    tab = next;
    if (next === 'installed' && installed.data === null) installed.load();
    if (next === 'updates' && updates.data === null) updates.load();
  }

  function updateOne(app: AppUpdate) {
    if (app.catalogId) engine.startTool('apps.update', { ids: [app.catalogId] }, `Updating ${app.name}`);
    else if (app.wingetId) engine.startTool('apps.update', { wingetIds: [app.wingetId] }, `Updating ${app.name}`);
  }
  function toggleInList(id: string) {
    selected = selected.includes(id) ? selected.filter((x) => x !== id) : [...selected, id];
  }
  function iconFor(app: InstalledApp) {
    return catalog.byId(app.catalogId ?? '') ?? { id: app.wingetId ?? app.name, name: app.name };
  }
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>App Store</h1>
      <p class="muted">Browse trusted apps, see what is installed, and keep catalog apps up to date.</p>
    </div>
  </header>

  <div class="tabs" role="tablist" aria-label="App Store">
    <button class:active={tab === 'store'} role="tab" aria-selected={tab === 'store'} onclick={() => loadTab('store')}>Store</button>
    <button class:active={tab === 'installed'} role="tab" aria-selected={tab === 'installed'} onclick={() => loadTab('installed')}>Installed{#if installed.data}<span class="badge">{installed.data.length}</span>{/if}</button>
    <button class:active={tab === 'updates'} role="tab" aria-selected={tab === 'updates'} onclick={() => loadTab('updates')}>Updates{#if updates.data?.length}<span class="badge hot">{updates.data.length}</span>{/if}</button>
  </div>

  {#if tab === 'store'}
    <AppPicker bind:selected onInspect={(app) => (inspected = app)} />
  {:else if tab === 'installed'}
    {#if installed.loading}<p class="muted">Loading installed apps…</p>
    {:else if installed.error}<div class="empty card"><p>Could not load installed apps.</p><p class="muted small">{installed.error}</p><button class="btn sm" onclick={() => installed.load(true)}>Retry</button></div>
    {:else if !installed.data?.length}<div class="empty card"><p>No installed apps were found.</p></div>
    {:else}<div class="app-list">
      {#each installed.data as app (app.wingetId ?? app.name)}
        <article class="app-row">
          <AppIcon app={iconFor(app)} />
          <div class="app-meta"><b>{app.name}</b><span class="muted small">Version {app.version || 'Unknown'} · {app.source}</span></div>
          {#if app.catalogId}<span class="store-badge">In Store</span>{/if}
        </article>
      {/each}
    </div>{/if}
  {:else}
    <div class="updates-head">
      <p class="muted">Updates are checked through your system package manager.</p>
      <button class="btn" disabled={engine.running || updates.loading || !updates.data?.length} onclick={() => engine.startTool('apps.updateAll', {}, 'Updating all apps')}><Icon name="refresh" size={15} /> Update all</button>
    </div>
    {#if updates.loading}<p class="muted">Checking for app updates…</p>
    {:else if updates.error}<div class="empty card"><p>Could not check for updates.</p><p class="muted small">{updates.error}</p><button class="btn sm" onclick={() => updates.load(true)}>Retry</button></div>
    {:else if !updates.data?.length}<div class="empty card"><Icon name="check" size={22} /><p>Your apps are up to date.</p></div>
    {:else}<div class="app-list">
      {#each updates.data as app (app.wingetId ?? app.name)}
        <article class="app-row">
          <AppIcon app={iconFor(app)} />
          <div class="app-meta"><b>{app.name}</b><span class="muted small">{app.version || 'Unknown'} → {app.availableVersion || 'Update available'} · {app.source}</span></div>
          {#if app.catalogId || app.wingetId}<button class="btn sm" disabled={engine.running} onclick={() => updateOne(app)}>Update</button>{/if}
        </article>
      {/each}
    </div>{/if}
  {/if}
</div>

<AppDetailsPanel
  bind:app={inspected}
  inList={inspected ? selected.includes(inspected.id) : false}
  onToggleList={toggleInList}
  onInstall={(id) => install([id])}
/>

{#if tab === 'store' && selected.length}
  <div class="actionbar" role="region" aria-label="Selection">
    <span><b>{selected.length}</b> {selected.length === 1 ? 'app' : 'apps'} selected</span>
    <button class="btn ghost sm" onclick={() => (selected = [])}>Clear</button>
    <span class="spacer"></span>
    <button class="btn primary" disabled={engine.running} onclick={() => install(selected)} title={engine.running ? 'Another task is running' : ''}>
      <Icon name="download" size={16} /> Install {selected.length} {selected.length === 1 ? 'app' : 'apps'}
    </button>
  </div>
{/if}

<style>
  .tabs { display: flex; gap: 6px; border-bottom: 1px solid var(--border); margin: 0 0 16px; }
  .tabs button { display: inline-flex; align-items: center; gap: 7px; padding: 9px 14px; border: 0; border-bottom: 2px solid transparent; background: none; color: var(--text-2); font: inherit; cursor: pointer; }
  .tabs button.active { color: var(--accent); border-bottom-color: var(--accent); font-weight: 600; }
  .badge { min-width: 19px; padding: 1px 6px; border-radius: 10px; background: var(--surface-2); color: var(--text-2); font-size: 11px; }
  .badge.hot { background: var(--accent); color: #fff; }
  .app-list { display: grid; gap: 8px; }
  .app-row { display: flex; align-items: center; gap: 14px; min-height: 64px; padding: 12px 16px; border: 1px solid var(--border); border-radius: var(--r-md); background: var(--surface); }
  .app-meta { display: grid; gap: 3px; min-width: 0; flex: 1; }
  .app-meta b { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .store-badge { padding: 3px 9px; border-radius: 999px; color: var(--success); background: color-mix(in srgb, var(--success) 12%, transparent); font-size: 11px; font-weight: 600; }
  .updates-head { display: flex; align-items: center; justify-content: space-between; gap: 12px; margin-bottom: 12px; }
  .updates-head p { margin: 0; }
  .empty { display: grid; justify-items: center; gap: 6px; padding: 36px; color: var(--muted); text-align: center; }
  .empty p { margin: 0; }
  @media (max-width: 640px) { .updates-head { align-items: flex-start; flex-direction: column; } .app-row { align-items: flex-start; } }
</style>
