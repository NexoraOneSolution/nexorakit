<script lang="ts">
  import { onMount } from 'svelte';
  import Icon from '../components/Icon.svelte';
  import ConfirmDialog from '../components/ConfirmDialog.svelte';
  import { useQuery } from '../lib/loader.svelte';
  import { engine } from '../lib/engine.svelte';
  import { pickSaveFile } from '../lib/tools';

  type InventorySection = { status: 'available' | 'partial' | 'unavailable'; message: string; items: Record<string, unknown>[] };
  type Inventory = {
    generatedAt: string;
    sections: Record<string, InventorySection>;
    privacy: { localOnly: boolean; excluded: string[] };
  };

  const inventory = useQuery<Inventory>('system.inventory');
  const sectionInfo = [
    ['operatingSystem', 'Operating system'], ['processor', 'Processor'], ['memory', 'Memory'],
    ['graphics', 'Graphics'], ['storage', 'Storage'], ['network', 'Network adapters'],
    ['firmware', 'System and firmware'], ['powerAndBattery', 'Power and battery'], ['driverHealth', 'Driver health']
  ] as const;
  let exportPath = $state('');
  let confirmExport = $state(false);

  onMount(() => inventory.load());

  function labelOf(key: string) {
    return key.replace(/([A-Z])/g, ' $1').replace(/^./, (c) => c.toUpperCase());
  }

  function valueOf(value: unknown): string {
    if (value === null || value === undefined || value === '') return 'Not reported';
    if (typeof value === 'boolean') return value ? 'Yes' : 'No';
    if (Array.isArray(value)) return value.length ? value.map(valueOf).join('; ') : 'None reported';
    if (typeof value === 'object') {
      return Object.entries(value as Record<string, unknown>)
        .map(([key, item]) => `${labelOf(key)}: ${valueOf(item)}`).join(' · ');
    }
    return String(value);
  }

  async function chooseExport() {
    const path = await pickSaveFile('Save redacted system inventory', 'NexoraOne-System-Inventory.json', 'JSON inventory', ['json']);
    if (path) { exportPath = path; confirmExport = true; }
  }

  function exportInventory() {
    engine.startTool('system.inventoryExport', { path: exportPath }, 'Saving redacted system inventory locally');
    exportPath = '';
  }

  const exportName = $derived(exportPath.split(/[\\/]/).pop() || 'System-Inventory.json');
  const availableSections = $derived(sectionInfo.filter(([key]) => inventory.data?.sections[key]?.status === 'available').length);
  const partialSections = $derived(sectionInfo.filter(([key]) => inventory.data?.sections[key]?.status === 'partial').length);
  const unavailableSections = $derived(sectionInfo.length - availableSections - partialSections);
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>System details</h1>
      <p class="muted">A local, read-only inventory of hardware, Windows, storage, network and drivers.</p>
    </div>
    <div class="actions">
      <button class="btn" disabled={inventory.loading || engine.running} onclick={() => inventory.load(true)}><Icon name="refresh" size={15} /> Refresh</button>
      <button class="btn primary" disabled={!inventory.data || inventory.loading || engine.running} onclick={chooseExport}><Icon name="download" size={15} /> Export redacted report</button>
    </div>
  </header>

  <section class="privacy card">
    <Icon name="shield" size={18} />
    <div><b>Private by design</b><p class="muted small">Inventory stays on this PC. NexoraOne Kit does not upload it. Values Windows cannot provide are shown as “Not reported”; the export preview lists excluded fields before you save.</p></div>
  </section>

  {#if inventory.loading && !inventory.data}
    <section class="card muted">Reading system information…</section>
  {:else if inventory.error}
    <section class="card error"><b>Could not read system information</b><span class="muted small">{inventory.error}</span><button class="btn sm" onclick={() => inventory.load(true)}>Try again</button></section>
  {:else if inventory.data}
    <p class="muted small summary">Updated {new Date(inventory.data.generatedAt).toLocaleString()} · {availableSections} available · {partialSections} partial · {unavailableSections} unavailable</p>
    <div class="sections">
      {#each sectionInfo as [key, title] (key)}
        {@const section = inventory.data.sections[key]}
        <section class="card section">
          <div class="section-head"><h2>{title}</h2><span class="badge" class:missing={section?.status === 'unavailable'} class:partial={section?.status === 'partial'}>{section?.status === 'available' ? 'Available' : section?.status === 'partial' ? 'Partial' : 'Unavailable'}</span></div>
          {#if !section || section.status === 'unavailable'}
            <p class="muted small">{section?.message || 'Windows did not provide this information.'}</p>
          {:else}
            {#if section.status === 'partial'}<p class="muted small">{section.message}</p>{/if}
            {#if !section.items.length}
            <p class="muted small">No entries reported.</p>
            {:else}
            <div class="rows">
              {#each section.items as item, index (`${key}-${index}`)}
                {#if 'label' in item && 'value' in item}
                  <div class="row"><span class="muted">{String(item.label)}</span><span>{valueOf(item.value)}</span></div>
                {:else}
                  {#each Object.entries(item) as [field, value] (`${key}-${index}-${field}`)}
                    <div class="row"><span class="muted">{labelOf(field)}</span><span>{valueOf(value)}</span></div>
                  {/each}
                {/if}
              {/each}
            </div>
            {/if}
          {/if}
        </section>
      {/each}
    </div>
  {/if}
</div>

<ConfirmDialog bind:open={confirmExport} title="Preview redacted inventory export" confirmLabel="Save report locally" onConfirm={exportInventory}>
  <p>The report will be saved as <b>{exportName}</b>. It includes {availableSections} available, {partialSections} partial and {unavailableSections} unavailable sections.</p>
  <p><b>Excluded:</b> usernames, serial numbers, product keys, IP and MAC addresses, full device identifiers, user file paths and process command lines.</p>
  <p>The export is created locally. It is not sent to NexoraOne or any other service.</p>
</ConfirmDialog>

<style>
  .actions { display: flex; flex-wrap: wrap; gap: 8px; }
  .privacy { display: flex; align-items: flex-start; gap: 12px; color: var(--accent); }
  .privacy p { margin: 4px 0 0; color: var(--muted); }
  .summary { margin: 10px 0; }
  .sections { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 10px; }
  .section { margin: 0; min-width: 0; }
  .section-head { display: flex; align-items: center; justify-content: space-between; gap: 10px; margin-bottom: 10px; }
  h2 { margin: 0; font-size: 16px; }
  .badge { border-radius: 99px; padding: 3px 8px; color: var(--success); background: color-mix(in srgb, var(--success) 12%, transparent); font-size: 11px; }
  .badge.missing { color: var(--muted); background: var(--surface-2); }
  .badge.partial { color: var(--warning); background: color-mix(in srgb, var(--warning) 12%, transparent); }
  .rows { display: grid; gap: 8px; }
  .row { display: grid; grid-template-columns: minmax(95px, .8fr) minmax(0, 1.5fr); gap: 12px; padding-bottom: 7px; border-bottom: 1px solid var(--border); font-size: 12px; }
  .row:last-child { border-bottom: 0; padding-bottom: 0; }
  .row span:last-child { overflow-wrap: anywhere; }
  .error { display: grid; justify-items: start; gap: 8px; }
  @media (max-width: 760px) { .sections { grid-template-columns: 1fr; } .ph { align-items: flex-start; flex-direction: column; } }
</style>
