<script lang="ts">
  import ConfirmDialog from '../components/ConfirmDialog.svelte';
  import Icon from '../components/Icon.svelte';
  import { engine } from '../lib/engine.svelte';
  import { useQuery } from '../lib/loader.svelte';
  import { openExternal } from '../lib/tauri';
  import { toasts } from '../lib/toasts.svelte';

  let { os, cleanup }: { os: string; cleanup: () => void } = $props();

  interface PrinterInfo {
    name: string;
    driverName: string;
    status: string;
    isDefault: boolean;
    queueLength: number;
    inkLevel: number | null;
    tonerLevel: number | null;
  }
  type PrinterAction = 'clear-queue' | 'print-test-page' | 'set-default' | 'open-maintenance';

  const printers = useQuery<PrinterInfo[]>('printers.list');
  $effect(() => {
    engine.finishedCount;
    if (os === 'windows') void printers.load();
  });

  const repairs = [
    { id: 'sfc', label: 'Check system files', hint: 'SFC scan: finds and repairs damaged Windows files.', slow: true },
    { id: 'dism', label: 'Repair Windows image', hint: 'DISM RestoreHealth: fixes the component store SFC relies on.', slow: true },
    { id: 'wu', label: 'Fix Windows Update', hint: 'Resets update services and the download cache.' },
    { id: 'network', label: 'Fix internet connection', hint: 'Resets Winsock and TCP/IP and flushes DNS. Restart afterwards.' },
    { id: 'store', label: 'Fix Microsoft Store', hint: 'Clears the Store cache.' },
    { id: 'search', label: 'Fix Windows Search', hint: 'Rebuilds the search index.' }
  ];
  let picked = $state<string[]>([]);
  let technician = $state('');
  let clearQueuePrinter = $state<PrinterInfo | null>(null);
  let confirmClearQueue = $state(false);
  let confirmRestartSpooler = $state(false);

  function runRepairs() {
    const items = repairs.filter((r) => picked.includes(r.id)).map((r) => ({ id: r.id, name: r.label }));
    engine.startTool('repair.run', { ids: picked }, `Running ${items.length} ${items.length === 1 ? 'repair' : 'repairs'}`, items);
  }

  function runPrinterAction(action: PrinterAction, printer: PrinterInfo) {
    const labels: Record<PrinterAction, string> = {
      'clear-queue': 'Clearing printer queue',
      'print-test-page': 'Printing test page',
      'set-default': 'Setting default printer',
      'open-maintenance': 'Opening printer maintenance'
    };
    engine.startTool('printers.action', { action, name: printer.name }, labels[action], [{ id: action, name: printer.name }]);
  }

  function clearPrinterQueue() {
    if (!clearQueuePrinter) return;
    runPrinterAction('clear-queue', clearQueuePrinter);
    clearQueuePrinter = null;
  }

  function restartSpooler() {
    engine.startTool('repair.run', { ids: ['spooler'] }, 'Restarting print spooler', [{ id: 'spooler', name: 'Print spooler' }]);
  }

  function printerUtility(printer: PrinterInfo) {
    const identity = `${printer.name} ${printer.driverName}`;
    if (/epson/i.test(identity)) return { name: 'Epson', url: 'https://epson.com/Support/Printers/sh/s1' };
    if (/canon/i.test(identity)) return { name: 'Canon', url: 'https://www.usa.canon.com/support' };
    if (/hewlett|\bhp\b/i.test(identity)) return { name: 'HP', url: 'https://support.hp.com/us-en/printers' };
    if (/brother/i.test(identity)) return { name: 'Brother', url: 'https://support.brother.com/g/b/productsearch.aspx' };
    return null;
  }

  async function openPrinterUtility(printer: PrinterInfo) {
    const utility = printerUtility(printer);
    if (!utility) return;
    try {
      await openExternal(utility.url);
    } catch (error) {
      toasts.push('error', `Could not open ${utility.name} printer software`, String(error));
    }
  }

  function toggle(id: string) {
    picked = picked.includes(id) ? picked.filter((x) => x !== id) : [...picked, id];
  }
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>Repair & clean</h1>
      <p class="muted">Free up space, fix common Windows problems and create reports.</p>
    </div>
  </header>

  <section class="card row">
    <span class="big"><Icon name="trash" size={22} /></span>
    <div class="grow">
      <h3>Free up space</h3>
      <p class="muted small">{os === 'windows'
        ? 'Removes temp files, the Windows Update cache, thumbnail and browser caches (close your browsers first), and empties the Recycle Bin.'
        : os === 'macos' ? 'Runs brew cleanup, clears user caches and flushes DNS.' : 'Cleans the package cache, old logs and unused Flatpak runtimes.'}</p>
    </div>
    <button class="btn primary" disabled={engine.running} onclick={cleanup}>Clean up</button>
  </section>

  {#if os === 'windows'}
    <section class="card">
      <div class="headrow">
        <h3><Icon name="wrench" size={16} /> Fix problems</h3>
        <button class="link small" onclick={() => (picked = picked.length === repairs.length ? [] : repairs.map((r) => r.id))}>{picked.length === repairs.length ? 'Unselect all' : 'Select all'}</button>
      </div>
      <ul class="repairs">
        {#each repairs as r (r.id)}
          {@const on = picked.includes(r.id)}
          <li>
            <button class="rep" class:on role="checkbox" aria-checked={on} onclick={() => toggle(r.id)}>
              <span class="tick"><Icon name="check" size={12} stroke={3} /></span>
              <span class="t"><b>{r.label}</b><span class="muted small">{r.hint}{r.slow ? ' Can take 10–30 minutes.' : ''}</span></span>
            </button>
          </li>
        {/each}
      </ul>
      <div class="foot">
        <button class="btn ghost" disabled={engine.running} onclick={() => engine.startTool('restore.point', {}, 'Creating a restore point')}><Icon name="shield" size={15} /> Create restore point</button>
        <button class="btn primary" disabled={engine.running || picked.length === 0} onclick={runRepairs}>Run {picked.length || ''} selected</button>
      </div>
    </section>

    <section class="card printer-manager" aria-labelledby="printers-title">
      <div class="printer-heading">
        <div>
          <h3 id="printers-title"><Icon name="file" size={16} /> Printers</h3>
          <p class="muted small">Check queues, set the default printer, or open driver maintenance.</p>
        </div>
        <div class="printer-heading-actions">
          <button class="btn ghost sm" disabled={printers.loading} onclick={() => printers.load()}><Icon name="refresh" size={14} /> Refresh</button>
          <button class="btn ghost sm" disabled={engine.running} onclick={() => (confirmRestartSpooler = true)}>Restart spooler</button>
        </div>
      </div>
      {#if printers.loading && !printers.data}
        <p class="muted small" role="status">Loading printers…</p>
      {:else if printers.error}
        <p class="bad small" role="alert">Could not load printers: {printers.error}</p>
        <button class="btn ghost sm" disabled={printers.loading} onclick={() => printers.load()}>Try again</button>
      {:else if !printers.data?.length}
        <p class="muted small">No printers were found on this PC.</p>
      {:else}
        <div class="printer-grid">
          {#each printers.data as printer (printer.name)}
            {@const utility = printerUtility(printer)}
            <article class="printer-card">
              <div class="printer-card-head">
                <div class="printer-title">
                  <h4>{printer.name}</h4>
                  {#if printer.driverName}<span class="muted small">{printer.driverName}</span>{/if}
                </div>
                {#if printer.isDefault}<span class="default-badge">Default</span>{/if}
              </div>
              <div class="printer-stats">
                <span><b>Status</b> {printer.status}</span>
                <span><b>Queued jobs</b> {printer.queueLength}</span>
                <span><b>Ink</b> {printer.inkLevel === null ? 'Not reported' : `${printer.inkLevel}%`}</span>
                <span><b>Toner</b> {printer.tonerLevel === null ? 'Not reported' : `${printer.tonerLevel}%`}</span>
              </div>
              <div class="printer-actions">
                <button class="btn sm" disabled={engine.running || printer.queueLength === 0} onclick={() => { clearQueuePrinter = printer; confirmClearQueue = true; }}>Clear queue</button>
                <button class="btn sm" disabled={engine.running} onclick={() => runPrinterAction('print-test-page', printer)}>Print test page</button>
                {#if !printer.isDefault}
                  <button class="btn sm" disabled={engine.running} onclick={() => runPrinterAction('set-default', printer)}>Set as default</button>
                {/if}
                <button class="btn sm" disabled={engine.running} onclick={() => runPrinterAction('open-maintenance', printer)}>Maintenance tab</button>
                {#if utility}
                  <button class="btn ghost sm" onclick={() => openPrinterUtility(printer)}>{utility.name} software</button>
                {/if}
              </div>
            </article>
          {/each}
        </div>
      {/if}
    </section>

    <section class="card">
      <h3><Icon name="file" size={16} /> Reports</h3>
      <div class="reports">
        <div class="rp">
          <b>System report</b>
          <span class="muted small">Branded HTML report: hardware, disk health, battery, installed apps and licence status. Saved to the Desktop.</span>
          <div class="inline">
            <input bind:value={technician} placeholder="Technician name (optional)" maxlength="80" aria-label="Technician name" />
            <button class="btn" disabled={engine.running} onclick={() => engine.startTool('report.system', { technician }, 'Creating system report')}>Create</button>
          </div>
        </div>
        <div class="rp">
          <b>Battery health</b>
          <span class="muted small">Laptop battery capacity and wear (Windows battery report).</span>
          <button class="btn" disabled={engine.running} onclick={() => engine.startTool('report.battery', {}, 'Creating battery report')}>Create</button>
        </div>
        <div class="rp">
          <b>Support bundle</b>
          <span class="muted small">Zips NexoraOne Kit logs and system info so you can attach them to a support request. Nothing is uploaded.</span>
          <button class="btn" disabled={engine.running} onclick={() => engine.startTool('report.support', {}, 'Creating support bundle')}>Create</button>
        </div>
      </div>
    </section>
  {/if}
</div>

<ConfirmDialog bind:open={confirmClearQueue} title="Clear {clearQueuePrinter?.name ?? 'printer'} queue?" confirmLabel="Clear queue" danger typeToConfirm="CLEAR" onConfirm={clearPrinterQueue}>
  <p>This permanently removes all queued print jobs for <b>{clearQueuePrinter?.name}</b>. Other printer queues are not affected.</p>
  <p>Type <b>CLEAR</b> to confirm.</p>
</ConfirmDialog>
<ConfirmDialog bind:open={confirmRestartSpooler} title="Restart the print spooler?" confirmLabel="Restart and clear jobs" danger typeToConfirm="CLEAR ALL JOBS" onConfirm={restartSpooler}>
  <p>The existing print repair clears pending jobs across <b>all printers</b> on this PC, then restarts the Windows Print Spooler.</p>
  <p>Type <b>CLEAR ALL JOBS</b> to confirm.</p>
</ConfirmDialog>

<style>
  .row { display: flex; align-items: center; gap: 16px; }
  .grow { flex: 1; min-width: 0; }
  .big { width: 44px; height: 44px; border-radius: 12px; display: grid; place-items: center; background: var(--surface-2); color: var(--accent); flex: none; }
  h3 { display: flex; align-items: center; gap: 8px; margin: 0 0 4px; font-size: 15px; }
  p { margin: 0; }
  .headrow { display: flex; justify-content: space-between; align-items: center; margin-bottom: 8px; }
  .repairs { list-style: none; margin: 0; padding: 0; display: grid; grid-template-columns: repeat(auto-fill, minmax(320px, 1fr)); gap: 8px; }
  .rep { width: 100%; display: flex; gap: 12px; align-items: flex-start; text-align: left; padding: 12px; border-radius: var(--r-md); border: 1px solid var(--border); background: var(--surface); color: var(--text); font: inherit; cursor: pointer; transition: all var(--t-fast); }
  .rep:hover { border-color: var(--border-strong); }
  .rep.on { border-color: var(--accent); background: color-mix(in srgb, var(--accent) 8%, var(--surface)); }
  .rep .t { display: grid; gap: 2px; }
  .tick { margin-top: 2px; width: 18px; height: 18px; border-radius: 5px; display: grid; place-items: center; border: 1.5px solid var(--border-strong); color: transparent; flex: none; }
  .on .tick { background: var(--accent); border-color: var(--accent); color: #fff; }
  .foot { display: flex; justify-content: flex-end; gap: 8px; margin-top: 12px; }
  .reports { display: grid; grid-template-columns: repeat(auto-fit, minmax(260px, 1fr)); gap: 10px; margin-top: 8px; }
  .rp { display: grid; gap: 6px; align-content: start; justify-items: start; padding: 14px; border-radius: var(--r-md); background: var(--surface-2); }
  .printer-manager { display: grid; gap: 12px; }
  .printer-heading { display: flex; align-items: flex-start; justify-content: space-between; gap: 16px; }
  .printer-heading h3 { margin-bottom: 4px; }
  .printer-heading-actions, .printer-actions { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
  .printer-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(300px, 1fr)); gap: 10px; }
  .printer-card { min-width: 0; display: grid; gap: 12px; padding: 14px; border: 1px solid var(--border); border-radius: var(--r-md); background: var(--surface); }
  .printer-card-head { display: flex; justify-content: space-between; align-items: flex-start; gap: 10px; }
  .printer-title { min-width: 0; display: grid; gap: 3px; }
  .printer-title h4 { margin: 0; font-size: 14px; overflow-wrap: anywhere; }
  .printer-stats { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 7px 12px; color: var(--text-2); font-size: 12px; }
  .printer-stats span { display: grid; gap: 2px; min-width: 0; overflow-wrap: anywhere; }
  .printer-stats b { color: var(--muted); font-size: 11px; font-weight: 500; }
  .default-badge { flex: none; padding: 3px 8px; border-radius: 999px; background: color-mix(in srgb, var(--accent) 12%, transparent); color: var(--accent); font-size: 11px; font-weight: 600; }
  .printer-actions { padding-top: 10px; border-top: 1px solid var(--border); }
  .printer-actions .btn { padding: 0 10px; }
  .inline { display: flex; gap: 8px; width: 100%; }
  input { flex: 1; min-width: 0; height: 36px; padding: 0 10px; border-radius: var(--r-md); border: 1px solid var(--border-strong); background: var(--surface); color: var(--text); font: inherit; font-size: 13px; }
  input:focus { outline: none; border-color: var(--accent); box-shadow: 0 0 0 3px var(--ring); }
</style>
