<script lang="ts">
  import Icon from '../components/Icon.svelte';
  import TweakList from '../components/TweakList.svelte';
  import ConfirmDialog from '../components/ConfirmDialog.svelte';
  import PhoneDebloat from '../components/PhoneDebloat.svelte';
  import { engine } from '../lib/engine.svelte';
  import { useQuery } from '../lib/loader.svelte';
  import type { TweakItem } from '../lib/types';

  interface TweakGroups { debloat: TweakItem[]; privacy: TweakItem[]; performance: TweakItem[]; explorer: TweakItem[] }
  interface Bloat { id: string; name: string; protected: boolean }

  const tweaks = useQuery<TweakGroups>('tweaks.list');
  const bloat = useQuery<Bloat[]>('bloat.list');
  $effect(() => { engine.finishedCount; tweaks.load(); bloat.load(); });

  let tab = $state<'tweaks' | 'apps' | 'phone'>('tweaks');
  let desired = $state<Record<string, boolean>>({});
  let pickApps = $state<string[]>([]);
  let confirmApps = $state(false);
  let confirmOneDrive = $state(false);
  let confirmUndoAll = $state(false);

  $effect(() => { engine.finishedCount; desired = {}; pickApps = []; });

  const sections = $derived(tweaks.data ? [
    { key: 'debloat', title: 'Debloat', icon: 'sparkles', hint: 'Ads, suggestions, Copilot and Bing in Search.', items: tweaks.data.debloat },
    { key: 'privacy', title: 'Privacy', icon: 'shield', hint: 'Telemetry, advertising ID, activity history and location.', items: tweaks.data.privacy },
    { key: 'explorer', title: 'Explorer & taskbar', icon: 'monitor', hint: 'File extensions, hidden files, classic right-click menu.', items: tweaks.data.explorer }
  ] : []);

  const pending = $derived(Object.keys(desired).length);
  const names = $derived(new Map([...(tweaks.data ? Object.values(tweaks.data).flat() : [])].map((t) => [t.id, t.name])));

  function applyChanges() {
    const apply = Object.entries(desired).filter(([, v]) => v).map(([k]) => k);
    const undo = Object.entries(desired).filter(([, v]) => !v).map(([k]) => k);
    const items = [...apply, ...undo].map((id) => ({ id, name: names.get(id) ?? id }));
    engine.startTool('tweaks.set', { apply, undo }, `Applying ${pending} ${pending === 1 ? 'change' : 'changes'}`, items);
  }

  const protectedPicked = $derived((bloat.data ?? []).filter((b) => b.protected && pickApps.includes(b.id)));
  function removeApps() {
    const items = pickApps.map((id) => ({ id, name: bloat.data?.find((b) => b.id === id)?.name ?? id }));
    engine.startTool('bloat.remove', { ids: pickApps, allowProtected: protectedPicked.length > 0 }, `Removing ${pickApps.length} preinstalled ${pickApps.length === 1 ? 'app' : 'apps'}`, items);
  }
  function togglePick(id: string) {
    pickApps = pickApps.includes(id) ? pickApps.filter((x) => x !== id) : [...pickApps, id];
  }
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>Debloat & privacy</h1>
      <p class="muted">Turn off ads and tracking and remove apps you don’t use. A restore point is created first, and every switch can be turned back.</p>
    </div>
  </header>

  <div class="tabs" role="tablist">
    <button role="tab" aria-selected={tab === 'tweaks'} class:on={tab === 'tweaks'} onclick={() => (tab = 'tweaks')}><Icon name="settings" size={15} /> Windows settings</button>
    <button role="tab" aria-selected={tab === 'apps'} class:on={tab === 'apps'} onclick={() => (tab = 'apps')}><Icon name="trash" size={15} /> Preinstalled apps {#if bloat.data}<span class="count">{bloat.data.length}</span>{/if}</button>
    <button role="tab" aria-selected={tab === 'phone'} class:on={tab === 'phone'} onclick={() => (tab = 'phone')}><Icon name="remote" size={15} /> Android phone</button>
  </div>

  {#if tab === 'tweaks'}
    {#if tweaks.error}<div class="card err"><Icon name="alert" size={18} /> {tweaks.error}</div>
    {:else if !tweaks.data}<div class="card"><div class="sk"></div><div class="sk"></div><div class="sk"></div></div>
    {:else}
      {#each sections as s (s.key)}
        <section class="card">
          <h3><Icon name={s.icon} size={16} /> {s.title}</h3>
          <p class="muted small hint">{s.hint}</p>
          <TweakList items={s.items} bind:desired />
        </section>
      {/each}
      <section class="card row">
        <div class="grow"><h3>Undo everything</h3><p class="muted small hint">Turn back every Windows setting NexoraOne Kit has changed on this PC.</p></div>
        <button class="btn" disabled={engine.running} onclick={() => (confirmUndoAll = true)}><Icon name="refresh" size={15} /> Undo all changes</button>
      </section>
    {/if}
  {:else if tab === 'phone'}
    <PhoneDebloat />
  {:else}
    {#if bloat.error}<div class="card err"><Icon name="alert" size={18} /> {bloat.error}</div>
    {:else if !bloat.data}<div class="card"><div class="sk"></div><div class="sk"></div></div>
    {:else}
      <section class="card">
        <h3><Icon name="trash" size={16} /> Remove preinstalled apps</h3>
        {#if bloat.data.length === 0}
          <p class="muted">No removable preinstalled apps found. This PC is already clean.</p>
        {:else}
          <p class="muted small hint">Only apps installed on this PC are shown. Removed apps can be reinstalled from the Microsoft Store.</p>
          <div class="apps">
            {#each bloat.data as b (b.id)}
              {@const on = pickApps.includes(b.id)}
              <button class="appchip" class:on role="checkbox" aria-checked={on} onclick={() => togglePick(b.id)}>
                <span class="tick"><Icon name="check" size={12} stroke={3} /></span>{b.name}
                {#if b.protected}<span class="lock" title="Core Windows app: kept unless you choose it"><Icon name="lock" size={12} /></span>{/if}
              </button>
            {/each}
          </div>
        {/if}
      </section>
      <section class="card row">
        <div class="grow"><h3>OneDrive</h3><p class="muted small hint">Uninstall OneDrive. Make sure your files are synced first; files already on this PC are kept.</p></div>
        <button class="btn" disabled={engine.running} onclick={() => (confirmOneDrive = true)}>Remove OneDrive</button>
      </section>
    {/if}
  {/if}
</div>

{#if tab === 'tweaks' && pending}
  <div class="actionbar">
    <span><b>{pending}</b> {pending === 1 ? 'change' : 'changes'} ready</span>
    <button class="btn ghost sm" onclick={() => (desired = {})}>Reset</button>
    <span class="spacer"></span>
    <button class="btn primary" disabled={engine.running} onclick={applyChanges}><Icon name="check" size={16} /> Apply changes</button>
  </div>
{:else if tab === 'apps' && pickApps.length}
  <div class="actionbar">
    <span><b>{pickApps.length}</b> selected</span>
    <button class="btn ghost sm" onclick={() => (pickApps = [])}>Clear</button>
    <span class="spacer"></span>
    <button class="btn danger" disabled={engine.running} onclick={() => (confirmApps = true)}><Icon name="trash" size={16} /> Remove {pickApps.length}</button>
  </div>
{/if}

<ConfirmDialog bind:open={confirmApps} title="Remove {pickApps.length} {pickApps.length === 1 ? 'app' : 'apps'}?" confirmLabel="Remove" danger
  typeToConfirm={protectedPicked.length ? 'REMOVE' : ''} onConfirm={removeApps}>
  <p>The selected apps are removed for all users on this PC. You can reinstall them from the Microsoft Store.</p>
  {#if protectedPicked.length}<p><b>Warning:</b> you selected core Windows apps ({protectedPicked.map((p) => p.name).join(', ')}). Only remove them if you are sure.</p>{/if}
</ConfirmDialog>
<ConfirmDialog bind:open={confirmOneDrive} title="Remove OneDrive?" confirmLabel="Remove OneDrive" danger onConfirm={() => engine.startTool('onedrive.remove', {}, 'Removing OneDrive')}>
  <p>Files that are only in the cloud will no longer sync to this PC. Files already on this PC stay where they are.</p>
</ConfirmDialog>
<ConfirmDialog bind:open={confirmUndoAll} title="Undo all NexoraOne Kit changes?" confirmLabel="Undo all" onConfirm={() => engine.startTool('tweaks.undoAll', {}, 'Undoing all changes')}>
  <p>Every Windows setting NexoraOne Kit changed goes back to how it was before.</p>
</ConfirmDialog>

<style>
  .tabs { display: inline-flex; gap: 2px; padding: 3px; border-radius: var(--r-md); background: var(--surface-2); margin-bottom: 14px; }
  .tabs button { display: inline-flex; align-items: center; gap: 6px; height: 34px; padding: 0 14px; border: 0; border-radius: calc(var(--r-md) - 3px); background: none; color: var(--text-2); font: inherit; font-size: 13px; cursor: pointer; }
  .tabs button.on { background: var(--surface); color: var(--text); font-weight: 600; box-shadow: var(--shadow-sm); }
  .count { font-size: 11px; opacity: 0.7; }
  h3 { display: flex; align-items: center; gap: 8px; margin: 0 0 2px; font-size: 15px; }
  .hint { margin: 0 0 8px; }
  .row { display: flex; align-items: center; gap: 16px; }
  .grow { flex: 1; }
  .err { display: flex; gap: 8px; align-items: center; color: var(--danger); }
  .apps { display: flex; flex-wrap: wrap; gap: 6px; }
  .appchip { display: inline-flex; align-items: center; gap: 8px; height: 34px; padding: 0 12px 0 8px; border-radius: 999px; border: 1px solid var(--border); background: var(--surface); color: var(--text); font: inherit; font-size: 13px; cursor: pointer; transition: all var(--t-fast); }
  .appchip:hover { border-color: var(--border-strong); }
  .appchip.on { border-color: var(--danger); background: color-mix(in srgb, var(--danger) 9%, var(--surface)); }
  .tick { width: 18px; height: 18px; border-radius: 50%; display: grid; place-items: center; border: 1.5px solid var(--border-strong); color: transparent; }
  .on .tick { background: var(--danger); border-color: var(--danger); color: #fff; }
  .lock { color: var(--warning); display: grid; }
  .sk { height: 40px; border-radius: var(--r-sm); background: var(--surface-2); margin-bottom: 8px; animation: pulse 1.2s ease-in-out infinite; }
  @keyframes pulse { 50% { opacity: 0.5; } }
</style>
