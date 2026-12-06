<script lang="ts">
  import { invoke } from '@tauri-apps/api/core';
  import Icon from './Icon.svelte';
  import ConfirmDialog from './ConfirmDialog.svelte';
  import { inTauri } from '../lib/tauri';
  import { revealPath } from '../lib/tools';
  import { toasts } from '../lib/toasts.svelte';

  interface PhoneApp { package: string; label: string; maker: string; tier: 'safe' | 'balanced' | 'removed'; installed: boolean }
  interface PhoneScan { serial: string; phone: string; maker: string; apps: PhoneApp[]; restoreFile: string }
  interface ActionResult { package: string; ok: boolean; message: string }

  let scan = $state<PhoneScan | null>(null);
  let busy = $state<string | null>(null);
  let error = $state<string | null>(null);
  let pick = $state<string[]>([]);
  let confirmRemove = $state(false);

  const installed = $derived((scan?.apps ?? []).filter((a) => a.installed));
  const removed = $derived((scan?.apps ?? []).filter((a) => !a.installed));
  const makers = $derived([...new Set(installed.map((a) => a.maker))]);

  async function connect() {
    if (!inTauri) { toasts.push('warning', 'Desktop app only', 'This works inside the NexoraOne Kit desktop app.'); return; }
    busy = 'Looking for the phone...';
    error = null;
    try {
      scan = await invoke<PhoneScan>('phone_debloat_scan');
      pick = pick.filter((p) => scan?.apps.some((a) => a.package === p && a.installed));
    } catch (e) {
      error = String(e);
      scan = null;
    } finally {
      busy = null;
    }
  }

  function preset(level: 'safe' | 'balanced') {
    pick = installed.filter((a) => a.tier === 'safe' || (level === 'balanced' && a.tier === 'balanced')).map((a) => a.package);
  }
  function toggle(p: string) {
    pick = pick.includes(p) ? pick.filter((x) => x !== p) : [...pick, p];
  }

  function report(kind: string, results: ActionResult[]) {
    const ok = results.filter((r) => r.ok).length;
    const bad = results.filter((r) => !r.ok);
    if (ok) toasts.push('success', `${kind} ${ok} ${ok === 1 ? 'app' : 'apps'}`, kind === 'Removed' ? 'They can be restored here at any time.' : 'They are back on the phone.');
    if (bad.length) toasts.push('warning', `${bad.length} not changed`, bad.map((b) => `${b.package}: ${b.message}`).join('\n').slice(0, 400));
  }

  async function removePicked() {
    if (!scan || pick.length === 0) return;
    busy = `Removing ${pick.length} ${pick.length === 1 ? 'app' : 'apps'}...`;
    try {
      report('Removed', await invoke<ActionResult[]>('phone_debloat_remove', { serial: scan.serial, packages: pick }));
      pick = [];
    } catch (e) {
      toasts.push('error', 'Could not remove apps', String(e));
    } finally {
      busy = null;
      await connect();
    }
  }

  async function restore(packages: string[]) {
    if (!scan || packages.length === 0) return;
    busy = `Restoring ${packages.length} ${packages.length === 1 ? 'app' : 'apps'}...`;
    try {
      report('Restored', await invoke<ActionResult[]>('phone_debloat_restore', { serial: scan.serial, packages }));
    } catch (e) {
      toasts.push('error', 'Could not restore apps', String(e));
    } finally {
      busy = null;
      await connect();
    }
  }
</script>

<section class="card">
  <h3><Icon name="remote" size={16} /> Remove preinstalled apps from an Android phone</h3>
  <p class="muted small hint">
    Plug the phone in with USB debugging on (Settings › Developer options). Apps are removed for the phone's owner only and
    stay on the phone's system part, so every one can be restored here, and a factory reset brings them all back. System parts
    (phone, settings, Google Play services, the keyboard and launcher) are never offered. Needs Google's Android Platform-Tools on this PC.
  </p>
  <div class="row">
    <button class="btn primary" disabled={!!busy} onclick={connect}><Icon name="refresh" size={15} /> {scan ? 'Scan again' : 'Connect phone'}</button>
    {#if busy}<span class="muted small">{busy}</span>{/if}
  </div>
  {#if error}<p class="bad small">{error}</p>{/if}
</section>

{#if scan}
  <section class="card">
    <div class="row">
      <div class="grow">
        <h3>{scan.phone || 'Android phone'}</h3>
        <p class="muted small hint">{installed.length} removable {installed.length === 1 ? 'app' : 'apps'} found{makers.length ? ` (${makers.join(', ')})` : ''}.</p>
      </div>
      <button class="btn" disabled={!!busy || installed.length === 0} onclick={() => preset('safe')}>Select Safe</button>
      <button class="btn" disabled={!!busy || installed.length === 0} onclick={() => preset('balanced')}>Select Balanced</button>
    </div>
    {#if installed.length === 0}
      <p class="muted">Nothing from the curated list is installed. This phone is already clean.</p>
    {:else}
      <div class="apps">
        {#each installed as a (a.package)}
          {@const on = pick.includes(a.package)}
          <button class="appchip" class:on role="checkbox" aria-checked={on} title={a.package} onclick={() => toggle(a.package)}>
            <span class="tick"><Icon name="check" size={12} stroke={3} /></span>{a.label}
            <span class="tier {a.tier}">{a.tier === 'safe' ? 'Safe' : 'Optional'}</span>
          </button>
        {/each}
      </div>
      <p class="muted small legend"><b>Safe</b>: ads, trackers and promo apps. <b>Optional</b>: store, browser or media apps you may not use.</p>
      <button class="btn danger" disabled={!!busy || pick.length === 0} onclick={() => (confirmRemove = true)}><Icon name="trash" size={15} /> Remove {pick.length || ''} from the phone</button>
    {/if}
  </section>

  {#if removed.length}
    <section class="card">
      <div class="row">
        <div class="grow">
          <h3><Icon name="refresh" size={16} /> Removed earlier ({removed.length})</h3>
          <p class="muted small hint">Still on the phone's system part. Restore puts them back for the owner.</p>
        </div>
        <button class="btn" disabled={!!busy} onclick={() => restore(removed.map((a) => a.package))}>Restore all</button>
        <button class="btn ghost" onclick={() => scan && revealPath(scan.restoreFile)}>Restore list</button>
      </div>
      <ul class="removed small">
        {#each removed as a (a.package)}
          <li><span>{a.label}{#if a.label !== a.package} <span class="muted">({a.package})</span>{/if}</span>
            <button class="btn ghost sm" disabled={!!busy} onclick={() => restore([a.package])}>Restore</button></li>
        {/each}
      </ul>
    </section>
  {/if}
{/if}

<ConfirmDialog bind:open={confirmRemove} title="Remove {pick.length} {pick.length === 1 ? 'app' : 'apps'} from the phone?" confirmLabel="Remove" danger onConfirm={removePicked}>
  <p>The apps disappear for the phone's owner. Their data is kept, and you can restore each one here later.</p>
</ConfirmDialog>

<style>
  h3 { display: flex; align-items: center; gap: 8px; margin: 0 0 2px; font-size: 15px; }
  .hint { margin: 0 0 8px; line-height: 1.45; }
  .row { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
  .grow { flex: 1; min-width: 200px; }
  .bad { color: var(--danger); white-space: pre-wrap; }
  .apps { display: flex; flex-wrap: wrap; gap: 6px; margin: 10px 0; }
  .appchip { display: inline-flex; align-items: center; gap: 8px; height: 34px; padding: 0 10px 0 8px; border-radius: 999px; border: 1px solid var(--border); background: var(--surface); color: var(--text); font: inherit; font-size: 13px; cursor: pointer; }
  .appchip.on { border-color: var(--danger); background: color-mix(in srgb, var(--danger) 9%, var(--surface)); }
  .tick { width: 18px; height: 18px; border-radius: 50%; display: grid; place-items: center; border: 1.5px solid var(--border-strong); color: transparent; }
  .on .tick { background: var(--danger); border-color: var(--danger); color: #fff; }
  .tier { font-size: 10.5px; padding: 1px 6px; border-radius: 999px; background: var(--surface-2); color: var(--text-2); }
  .tier.safe { color: var(--ok, #16a34a); }
  .legend { margin: 0 0 10px; }
  .removed { list-style: none; padding: 0; margin: 8px 0 0; display: grid; gap: 4px; }
  .removed li { display: flex; justify-content: space-between; align-items: center; gap: 10px; }
</style>
