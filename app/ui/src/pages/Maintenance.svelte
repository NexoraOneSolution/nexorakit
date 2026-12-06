<script lang="ts">
  import Icon from '../components/Icon.svelte';
  import ConfirmDialog from '../components/ConfirmDialog.svelte';
  import { engine } from '../lib/engine.svelte';
  import { useQuery } from '../lib/loader.svelte';
  import { openExternal } from '../lib/tauri';

  interface PrinterItem {
    Name: string;
    DriverName: string;
    PortName: string;
    Status: string;
    IsDefault: boolean;
    QueueLength: number;
    InkLevels?: Array<{ Name: string; Level: number }>;
    BrandName?: string;
    BrandUrl?: string;
  }

  interface PrinterDiagnosticCheck {
    Id: string;
    Name: string;
    Status: 'OK' | 'Warning' | 'Error' | 'Unknown';
    Message: string;
  }

  interface PrinterDiagnostics {
    PrinterName: string;
    Checks: PrinterDiagnosticCheck[];
  }

  let { os, cleanup }: { os: string; cleanup: () => void } = $props();

  const printersQ = useQuery<PrinterItem[]>('printers.list');
  let diagnosticsPrinter = $state('');
  const printerDiagnosticsQ = useQuery<PrinterDiagnostics>('printers.diagnostics', () => ({ name: diagnosticsPrinter }));
  $effect(() => { if (os === 'windows') printersQ.load(); });

  let confirmClearOpen = $state(false);
  let targetPrinter = $state('');

  function askClearQueue(name: string) {
    targetPrinter = name;
    confirmClearOpen = true;
  }
  async function runPrinterAction(tool: string, name: string, label: string) {
    await engine.startTool(tool, { name }, label);
    printersQ.load(true);
  }
  async function togglePrinterDiagnostics(name: string) {
    if (diagnosticsPrinter === name) {
      diagnosticsPrinter = '';
      return;
    }
    diagnosticsPrinter = name;
    await printerDiagnosticsQ.load(true);
  }

  const printerMaintenanceOptions = [
    { label: 'Nozzle check / print quality' },
    { label: 'Print-head cleaning' },
    { label: 'Print-head alignment' },
    { label: 'Ink / toner status' },
    { label: 'Paper feed / roller cleaning' }
  ];

  const repairs = [
    { id: 'sfc', label: 'Check system files', hint: 'SFC scan: finds and repairs damaged Windows files.', slow: true },
    { id: 'dism', label: 'Repair Windows image', hint: 'DISM RestoreHealth: fixes the component store SFC relies on.', slow: true },
    { id: 'wu', label: 'Fix Windows Update', hint: 'Resets update services and the download cache.' },
    { id: 'network', label: 'Fix internet connection', hint: 'Resets Winsock and TCP/IP and flushes DNS. Restart afterwards.' },
    { id: 'store', label: 'Fix Microsoft Store', hint: 'Clears the Store cache.' },
    { id: 'spooler', label: 'Fix printing', hint: 'Restarts the print spooler and clears stuck print jobs.' },
    { id: 'search', label: 'Fix Windows Search', hint: 'Rebuilds the search index.' }
  ];
  let picked = $state<string[]>([]);
  let technician = $state('');

  function runRepairs() {
    const items = repairs.filter((r) => picked.includes(r.id)).map((r) => ({ id: r.id, name: r.label }));
    engine.startTool('repair.run', { ids: picked }, `Running ${items.length} ${items.length === 1 ? 'repair' : 'repairs'}`, items);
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

    <section class="card">
      <div class="headrow">
        <h3><Icon name="file" size={16} /> Printers</h3>
        <div class="inline-actions">
          <button class="btn ghost sm" disabled={engine.running} onclick={() => engine.startTool('repair.run', { ids: ['spooler'] }, 'Restarting print spooler')}>
            <Icon name="refresh" size={14} /> Restart spooler
          </button>
          <button class="btn ghost sm" disabled={printersQ.loading} onclick={() => printersQ.load(true)}>
            Refresh
          </button>
        </div>
      </div>
      <p class="muted small">Diagnostics use Windows printer and queue status. Model-specific maintenance is provided by the installed printer driver.</p>
      {#if printersQ.loading}
        <p class="muted small">Checking installed printers…</p>
      {:else if printersQ.error}
        <p class="muted small">{printersQ.error}</p>
      {:else if !printersQ.data || printersQ.data.length === 0}
        <p class="muted small">No printers found on this PC.</p>
      {:else}
        <ul class="printers">
          {#each printersQ.data as p (p.Name)}
            <li class="printer-row">
              <div class="printer-info">
                <div class="printer-title">
                  <b>{p.Name}</b>
                  {#if p.IsDefault}<span class="pill-default">Default</span>{/if}
                  <span class="muted small">{p.Status} · {p.QueueLength} {p.QueueLength === 1 ? 'job' : 'jobs'} in queue</span>
                </div>
                <span class="muted small">{p.DriverName} ({p.PortName})</span>
                {#if p.InkLevels && p.InkLevels.length > 0}
                  <span class="muted small">Ink/Toner: {p.InkLevels.map((i) => `${i.Name}: ${i.Level}%`).join(', ')}</span>
                {/if}
              </div>
              <div class="printer-actions">
                <button class="btn sm" disabled={engine.running || p.IsDefault} onclick={() => runPrinterAction('printers.setDefault', p.Name, `Setting ${p.Name} as default`)}>Set default</button>
                <button class="btn sm" disabled={engine.running} onclick={() => runPrinterAction('printers.testPage', p.Name, `Sending test page to ${p.Name}`)}>Test page</button>
                <button class="btn sm" disabled={engine.running} onclick={() => runPrinterAction('printers.maintenance', p.Name, `Opening driver controls for ${p.Name}`)}>Driver controls</button>
                <button class="btn sm" aria-expanded={diagnosticsPrinter === p.Name} onclick={() => togglePrinterDiagnostics(p.Name)}>Diagnostics</button>
                <button class="btn sm ghost" disabled={engine.running} onclick={() => askClearQueue(p.Name)}>Clear queue</button>
                {#if p.BrandUrl}
                  <button class="btn sm ghost" title={p.BrandName === 'Windows printer help' ? 'General Windows help; not a model-specific guide.' : `Official ${p.BrandName} support.`} onclick={() => openExternal(p.BrandUrl!)}>
                    {#if p.BrandName === 'Windows printer help'}Windows printer help{:else}{p.BrandName} support{/if}
                    <Icon name="external" size={12} />
                  </button>
                {/if}
              </div>
              {#if diagnosticsPrinter === p.Name}
                <div class="printer-diagnostics">
                  <b>Windows checks</b>
                  {#if printerDiagnosticsQ.loading}
                    <span class="muted small">Checking printer and queue…</span>
                  {:else if printerDiagnosticsQ.error}
                    <span class="muted small">{printerDiagnosticsQ.error}</span>
                  {:else if printerDiagnosticsQ.data?.PrinterName === p.Name}
                    <ul class="diagnostic-checks">
                      {#each printerDiagnosticsQ.data.Checks as check (check.Id)}
                        <li>
                          <span class="diagnostic-status" class:good={check.Status === 'OK'} class:warning={check.Status === 'Warning'} class:error={check.Status === 'Error'}>{check.Status}</span>
                          <span><b>{check.Name}:</b> {check.Message}</span>
                        </li>
                      {/each}
                    </ul>
                  {/if}
                  <b>Maintenance options</b>
                  <p class="muted small">Choose an item to open this printer's installed driver controls. Select the matching operation in that window; availability varies by model. NexoraKit does not claim the maintenance action ran.</p>
                  <div class="printer-maintenance-options">
                    {#each printerMaintenanceOptions as option (option.label)}
                      <button class="btn sm" disabled={engine.running} onclick={() => runPrinterAction('printers.maintenance', p.Name, `Opening driver controls for ${option.label} on ${p.Name}`)}>{option.label}</button>
                    {/each}
                  </div>
                </div>
              {/if}
            </li>
          {/each}
        </ul>
      {/if}
    </section>
  {/if}
</div>

<ConfirmDialog
  bind:open={confirmClearOpen}
  title="Clear print queue?"
  confirmLabel="Clear queue"
  danger={true}
  onConfirm={() => runPrinterAction('printers.clearQueue', targetPrinter, `Clearing print queue for ${targetPrinter}`)}
>
  <p>This cancels all pending print jobs for <b>{targetPrinter}</b>.</p>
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
  .inline { display: flex; gap: 8px; width: 100%; }
  .inline-actions { display: flex; gap: 6px; align-items: center; }
  .printers { list-style: none; margin: 8px 0 0; padding: 0; display: grid; gap: 8px; }
  .printer-row { display: flex; flex-wrap: wrap; justify-content: space-between; align-items: center; gap: 10px; padding: 12px; border-radius: var(--r-md); background: var(--surface-2); border: 1px solid var(--border); }
  .printer-info { display: grid; gap: 2px; min-width: 220px; flex: 1; }
  .printer-title { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
  .pill-default { font-size: 11px; font-weight: 600; padding: 1px 7px; border-radius: 999px; background: var(--accent); color: #fff; }
  .printer-actions { display: flex; flex-wrap: wrap; gap: 6px; align-items: center; }
  .printer-diagnostics { display: grid; gap: 8px; width: 100%; padding-top: 10px; border-top: 1px solid var(--border); }
  .diagnostic-checks { list-style: none; display: grid; gap: 6px; margin: 0; padding: 0; }
  .diagnostic-checks li { display: flex; align-items: baseline; gap: 8px; font-size: 12px; }
  .diagnostic-status { min-width: 62px; font-weight: 700; }
  .diagnostic-status.good { color: var(--success, var(--accent)); }
  .diagnostic-status.warning { color: var(--warning, var(--accent)); }
  .diagnostic-status.error { color: var(--danger, var(--accent)); }
  .printer-maintenance-options { display: flex; flex-wrap: wrap; gap: 6px; }
  input { flex: 1; min-width: 0; height: 36px; padding: 0 10px; border-radius: var(--r-md); border: 1px solid var(--border-strong); background: var(--surface); color: var(--text); font: inherit; font-size: 13px; }
  input:focus { outline: none; border-color: var(--accent); box-shadow: 0 0 0 3px var(--ring); }
</style>
