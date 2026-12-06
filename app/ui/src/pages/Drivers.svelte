<script lang="ts">
  import { onMount } from 'svelte';
  import Icon from '../components/Icon.svelte';
  import ConfirmDialog from '../components/ConfirmDialog.svelte';
  import { engine } from '../lib/engine.svelte';
  import { useQuery } from '../lib/loader.svelte';
  import { pickFolder } from '../lib/tools';

  type Driver = { id: string; device: string; class: string; provider: string; version: string; date: string; signed: boolean; problemCode: number };
  type DriverProblem = { id: string; device: string; class: string; code: number; cause: string; fix: string };
  type DriverUpdate = { id: string; title: string; device: string; provider: string; version: string; date: string };

  const inventory = useQuery<Driver[]>('drivers.list');
  const problems = useQuery<DriverProblem[]>('drivers.problems');
  let updates = $state<DriverUpdate[]>([]);
  let updatesScanned = $state(false);
  let selected = $state<string[]>([]);
  let confirmInstall = $state(false);
  let confirmRestore = $state(false);
  let restoreFolder = $state('');
  let previousFinished = engine.finishedCount;

  onMount(() => { inventory.load(); problems.load(); });
  $effect(() => {
    const result = engine.lastData;
    if (result?.step === 'drivers.scanUpdates' && Array.isArray(result.value.updates)) {
      updates = result.value.updates as DriverUpdate[];
      selected = [];
      updatesScanned = true;
    }
    const finished = engine.finishedCount;
    if (finished !== previousFinished) {
      previousFinished = finished;
      inventory.load();
      problems.load();
    }
  });

  function toggleUpdate(id: string) {
    selected = selected.includes(id) ? selected.filter((item) => item !== id) : [...selected, id];
  }

  async function backupDrivers() {
    const folder = await pickFolder('Choose where to save the driver backup');
    if (folder) engine.startTool('drivers.backup', { folder: `${folder}\\NexoraOne Kit-Drivers-${new Date().toISOString().slice(0, 10)}` }, 'Backing up drivers');
  }

  async function chooseRestoreFolder() {
    const folder = await pickFolder('Choose a NexoraOne Kit driver backup folder');
    if (folder) { restoreFolder = folder; confirmRestore = true; }
  }

  function installSelected() {
    engine.startTool('drivers.installUpdates', { ids: selected }, `Installing ${selected.length} driver update${selected.length === 1 ? '' : 's'}`);
    confirmInstall = false;
  }
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>Drivers</h1>
      <p class="muted">Review device problems, check Windows Update for drivers, and protect your current drivers before changes.</p>
    </div>
    <button class="btn" disabled={engine.running} onclick={() => engine.startTool('drivers.rescan', {}, 'Scanning for hardware changes')}><Icon name="refresh" size={15} /> Rescan devices</button>
  </header>

  {#if problems.loading}
    <section class="card"><p class="muted">Checking devices…</p></section>
  {:else if problems.error}
    <section class="card error"><b>Could not check device status</b><span class="muted small">{problems.error}</span><button class="btn sm" onclick={() => problems.load(true)}>Retry</button></section>
  {:else if problems.data?.length}
    <section class="problem-card">
      <div class="section-title"><Icon name="alert" size={18} /><div><h2>Devices that need attention</h2><p class="muted small">Windows reports {problems.data.length} device issue{problems.data.length === 1 ? '' : 's'}.</p></div></div>
      <div class="problem-list">
        {#each problems.data as problem (problem.id)}
          <article class="problem-row">
            <div class="driver-copy"><b>{problem.device || 'Unnamed device'}</b><span class="muted small">{problem.class || 'Unknown class'} · Code {problem.code}: {problem.cause}</span><span class="small">{problem.fix}</span></div>
            <button class="btn sm" disabled={engine.running} onclick={() => engine.startTool('drivers.scanUpdates', {}, 'Checking Windows Update for drivers')}><Icon name="search" size={14} /> Find updates</button>
          </article>
        {/each}
      </div>
    </section>
  {:else}
    <section class="card good"><Icon name="check" size={17} /> No device problems reported by Windows.</section>
  {/if}

  <section class="card">
    <div class="section-head">
      <div><h2>Driver updates</h2><p class="muted small">Updates come from Windows Update and are limited to the driver category.</p></div>
      <button class="btn" disabled={engine.running} onclick={() => { updates = []; updatesScanned = false; engine.startTool('drivers.scanUpdates', {}, 'Checking Windows Update for drivers'); }}><Icon name="search" size={15} /> Find updates</button>
    </div>
    {#if !updatesScanned}
      <p class="muted small">Scan to check for available driver updates.</p>
    {:else if !updates.length}
      <p class="muted small">No driver updates are currently available from Windows Update.</p>
    {:else}
      <div class="update-list">
        {#each updates as update (update.id)}
          <label class="update-row">
            <input type="checkbox" checked={selected.includes(update.id)} onchange={() => toggleUpdate(update.id)} />
            <span class="driver-copy"><b>{update.device || update.title}</b><span class="muted small">{update.provider || 'Microsoft Update'} · Version {update.version || 'Not provided'}{update.date ? ` · ${update.date}` : ''}</span><span class="muted small">{update.title}</span></span>
          </label>
        {/each}
      </div>
      <div class="update-actions"><span class="muted small">{selected.length} selected</span><button class="btn primary" disabled={engine.running || !selected.length} onclick={() => (confirmInstall = true)}><Icon name="download" size={15} /> Install selected</button></div>
    {/if}
  </section>

  <section class="card">
    <div class="section-head">
      <div><h2>All drivers</h2><p class="muted small">Device driver details reported by Windows.</p></div>
      <div class="driver-actions">
        <button class="btn sm" disabled={engine.running} onclick={backupDrivers}><Icon name="download" size={14} /> Back up drivers</button>
        <button class="btn sm" disabled={engine.running} onclick={chooseRestoreFolder}><Icon name="refresh" size={14} /> Restore backup</button>
      </div>
    </div>
    {#if inventory.loading}<p class="muted small">Loading drivers…</p>
    {:else if inventory.error}<div class="error"><span class="muted small">{inventory.error}</span><button class="btn sm" onclick={() => inventory.load(true)}>Retry</button></div>
    {:else if !inventory.data?.length}<p class="muted small">Windows did not return any driver records.</p>
    {:else}
      <div class="table-wrap"><table>
        <thead><tr><th>Device</th><th>Class</th><th>Provider</th><th>Version</th><th>Date</th><th>Signature</th></tr></thead>
        <tbody>
          {#each inventory.data as driver (driver.id)}
            <tr><td>{driver.device || 'Unnamed device'}</td><td>{driver.class || '—'}</td><td>{driver.provider || '—'}</td><td>{driver.version || '—'}</td><td>{driver.date || '—'}</td><td><span class:unsigned={!driver.signed} class="signature">{driver.signed ? 'Signed' : 'Unsigned'}</span></td></tr>
          {/each}
        </tbody>
      </table></div>
      <p class="muted small count">{inventory.data.length} driver records</p>
    {/if}
  </section>
</div>

<ConfirmDialog bind:open={confirmInstall} title="Install selected driver updates?" confirmLabel="Install updates" onConfirm={installSelected}>
  <p>Windows Update will download and install {selected.length} selected driver update{selected.length === 1 ? '' : 's'}. NexoraOne Kit will create a restore point first. A restart may be required.</p>
</ConfirmDialog>
<ConfirmDialog bind:open={confirmRestore} title="Restore this driver backup?" confirmLabel="Restore drivers" onConfirm={() => engine.startTool('drivers.restore', { folder: restoreFolder }, 'Restoring drivers')}>
  <p>Installs driver files found in:</p><p><code>{restoreFolder}</code></p><p>Only restore a backup you trust. Windows may need to restart.</p>
</ConfirmDialog>

<style>
  .page h2 { margin: 0; font-size: 17px; }
  .card { padding: 18px; }
  .section-head, .section-title { display: flex; align-items: center; justify-content: space-between; gap: 14px; }
  .section-head p, .section-title p { margin: 3px 0 0; }
  .section-title { justify-content: flex-start; color: var(--warning); margin-bottom: 14px; }
  .section-title h2 { color: var(--text); }
  .problem-card { margin-bottom: 10px; padding: 18px; border: 1px solid color-mix(in srgb, var(--warning) 36%, var(--border)); border-radius: var(--r-lg); background: color-mix(in srgb, var(--warning) 5%, var(--surface)); }
  .problem-list, .update-list { display: grid; gap: 8px; }
  .problem-row, .update-row { display: flex; align-items: center; gap: 14px; padding: 12px; border: 1px solid var(--border); border-radius: var(--r-md); background: var(--surface); }
  .problem-row .btn { flex: none; }
  .driver-copy { display: grid; gap: 3px; min-width: 0; flex: 1; }
  .driver-copy b { overflow-wrap: anywhere; }
  .update-row { cursor: pointer; }
  .update-row input { flex: none; width: 16px; height: 16px; accent-color: var(--accent); }
  .update-actions { display: flex; justify-content: flex-end; align-items: center; gap: 12px; margin-top: 12px; }
  .driver-actions { display: flex; gap: 6px; flex-wrap: wrap; }
  .table-wrap { margin-top: 14px; overflow: auto; }
  table { width: 100%; min-width: 780px; border-collapse: collapse; text-align: left; font-size: 12px; }
  th { color: var(--muted); font-weight: 600; }
  th, td { padding: 9px 10px; border-bottom: 1px solid var(--border); }
  td:first-child { max-width: 320px; overflow-wrap: anywhere; color: var(--text); }
  .signature { color: var(--success); }
  .signature.unsigned { color: var(--danger); font-weight: 600; }
  .count { margin: 10px 0 0; text-align: right; }
  .good { display: flex; align-items: center; gap: 9px; color: var(--success); }
  .error { display: grid; justify-items: start; gap: 8px; }
  .driver-actions button { white-space: nowrap; }
  @media (max-width: 720px) { .section-head { align-items: flex-start; flex-direction: column; } .problem-row { align-items: flex-start; flex-direction: column; } }
</style>
