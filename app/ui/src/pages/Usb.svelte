<script lang="ts">
  import Icon from '../components/Icon.svelte';
  import ConfirmDialog from '../components/ConfirmDialog.svelte';
  import { engine } from '../lib/engine.svelte';
  import { useQuery } from '../lib/loader.svelte';
  import { openExternal } from '../lib/tauri';
  import { pickOpenFile, pickSaveFile } from '../lib/tools';

  interface UsbDisk { number: number; name: string; sizeGB: number; partition: string }
  type IsoGroup = 'windows' | 'windows-legacy' | 'windows-lite' | 'rescue' | 'linux' | 'macos' | 'raspberrypi';
  interface IsoEntry {
    id: string;
    name: string;
    group: IsoGroup;
    downloadPage?: string;
    officialDomain?: string;
    checksumPage?: string;
    downloadUrl?: string;
    downloadSha256?: string;
    writeMode: 'wim-copy' | 'raw' | 'none';
    minUsbGB: number;
    notes?: string;
    mode?: 'bring-your-own' | 'build-yourself';
    writer?: string;
  }

  const GROUP_LABELS: { id: IsoGroup; label: string }[] = [
    { id: 'windows', label: 'Windows' },
    { id: 'windows-legacy', label: 'Older Windows' },
    { id: 'windows-lite', label: 'Windows Lite' },
    { id: 'rescue', label: 'Rescue' },
    { id: 'linux', label: 'Linux' },
    { id: 'macos', label: 'macOS' },
    { id: 'raspberrypi', label: 'Raspberry Pi' },
  ];

  const isos = useQuery<IsoEntry[]>('isos.list');
  const disks = useQuery<UsbDisk[]>('usb.list');
  let seenFinishedCount = engine.finishedCount;
  $effect(() => { isos.load(); });
  $effect(() => {
    const finished = engine.finishedCount;
    if (finished === seenFinishedCount) return;
    seenFinishedCount = finished;
    disks.load();
    if (engine.result === 'ok' && engine.outputPath) iso = engine.outputPath;
  });

  let activeGroup = $state<IsoGroup>('windows');
  let selectedIsoId = $state<string>('win11');
  let iso = $state('');
  let disk = $state<number | null>(null);
  let confirm = $state(false);

  const groupItems = $derived((isos.data ?? []).filter((x) => x.group === activeGroup));
  const selectedIso = $derived(
    (isos.data ?? []).find((x) => x.id === selectedIsoId) ?? groupItems[0] ?? null
  );
  const canFlash = $derived(!!selectedIso && selectedIso.writeMode !== 'none');
  const minGB = $derived(selectedIso?.minUsbGB ?? 8);
  const chosen = $derived(disks.data?.find((d) => d.number === disk));
  const tooSmall = $derived(!!chosen && chosen.sizeGB < (minGB - 0.5));

  function selectGroup(g: IsoGroup) {
    activeGroup = g;
    const first = (isos.data ?? []).find((x) => x.group === g);
    if (first) selectedIsoId = first.id;
    iso = '';
  }

  function selectEntry(entry: IsoEntry) {
    selectedIsoId = entry.id;
    iso = '';
  }

  async function chooseIso() {
    const label = selectedIso?.name ?? 'OS';
    const f = await pickOpenFile(`Choose a ${label} image`, 'Disk image', ['iso', 'img']);
    if (f) iso = f;
  }

  async function downloadIso() {
    if (!selectedIso?.downloadUrl || !selectedIso.downloadSha256 || engine.running) return;
    const name = selectedIso.downloadUrl.split('/').pop()?.split('?')[0] ?? `${selectedIso.id}.iso`;
    const extension = name.toLowerCase().endsWith('.img') ? 'img' : 'iso';
    const path = await pickSaveFile(`Save ${selectedIso.name}`, name, 'Disk image', [extension]);
    if (!path) return;
    await engine.startTool('isos.download', { id: selectedIso.id, path }, `Downloading ${selectedIso.name} from its official source`);
  }

  function create() {
    if (disk === null || !selectedIso || selectedIso.writeMode === 'none') return;
    if (selectedIso.writeMode === 'raw') {
      engine.startTool('usb.write', { iso, disk, confirmDisk: disk }, `Writing ${selectedIso.name} to disk ${disk}`);
    } else {
      engine.startTool('usb.create', { iso, disk, confirmDisk: disk }, `Creating ${selectedIso.name} USB on disk ${disk}`);
    }
  }
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>USB maker</h1>
      <p class="muted">Create a bootable USB drive from official Windows, Linux, Rescue, macOS, or Raspberry Pi images.</p>
    </div>
  </header>

  <ol class="steps">
    <li class="card">
      <span class="n" class:done={!!selectedIso}>{#if selectedIso}<Icon name="check" size={14} stroke={3} />{:else}1{/if}</span>
      <div class="grow">
        <h3>Choose an OS or rescue image</h3>
        <div class="tabs" role="tablist" aria-label="OS categories">
          {#each GROUP_LABELS as g (g.id)}
            <button role="tab" aria-selected={activeGroup === g.id} class:on={activeGroup === g.id} onclick={() => selectGroup(g.id)}>
              {g.label}
            </button>
          {/each}
        </div>
        {#if isos.loading && !isos.data}
          <p class="muted small">Loading ISO library…</p>
        {:else if isos.error}
          <p class="bad small">{isos.error}</p>
        {:else}
          <div class="iso-grid" role="radiogroup" aria-label="ISO entries">
            {#each groupItems as item (item.id)}
              <button role="radio" aria-checked={selectedIso?.id === item.id} class="iso-card" class:on={selectedIso?.id === item.id} onclick={() => selectEntry(item)}>
                <b>{item.name}</b>
                <span class="muted small">Min {item.minUsbGB} GB · {item.writeMode === 'wim-copy' ? 'Windows USB' : item.writeMode === 'raw' ? 'Raw image' : 'External tool/guide'}</span>
              </button>
            {/each}
          </div>
          {#if selectedIso}
            <div class="iso-detail">
              <p class="muted small">{selectedIso.notes ?? ''}</p>
              <div class="iso-links">
                {#if selectedIso.mode !== 'bring-your-own' && selectedIso.downloadPage}
                  <button class="btn ghost sm" onclick={() => selectedIso?.downloadPage && openExternal(selectedIso.downloadPage)}>
                    <Icon name="external" size={14} /> {selectedIso.downloadUrl ? 'Official download page' : selectedIso.writeMode === 'none' ? 'Open official guide / tool' : 'Get ISO from publisher'}
                  </button>
                {/if}
                {#if selectedIso.downloadUrl && selectedIso.downloadSha256}
                  <button class="btn sm" disabled={engine.running} title={engine.running ? 'Wait for or cancel the current task before downloading.' : ''} onclick={downloadIso}>
                    <Icon name="download" size={14} /> Download and verify SHA-256
                  </button>
                {/if}
                {#if selectedIso.checksumPage && selectedIso.checksumPage !== selectedIso.downloadPage}
                  <button class="btn ghost sm" onclick={() => selectedIso?.checksumPage && openExternal(selectedIso.checksumPage)}>
                    <Icon name="shield" size={14} /> Official checksums
                  </button>
                {/if}
              </div>
              {#if engine.running}
                <p class="muted small" role="status">
                  {engine.label || 'Another task'} is running. Wait for it to finish or cancel it from the task panel before downloading.
                </p>
              {/if}
            </div>
          {/if}
        {/if}
      </div>
    </li>

    {#if canFlash}
      <li class="card">
        <span class="n" class:done={!!iso}>{#if iso}<Icon name="check" size={14} stroke={3} />{:else}2{/if}</span>
        <div class="grow">
          <h3>Choose the downloaded ISO / IMG file</h3>
          {#if iso}<p class="path"><Icon name="file" size={14} /> {iso}</p>{:else}<p class="muted small">Select the official file you downloaded (usually in Downloads).</p>{/if}
        </div>
        <button class="btn" onclick={chooseIso}>{iso ? 'Change' : 'Choose file'}</button>
      </li>

      <li class="card">
        <span class="n" class:done={disk !== null}>{#if disk !== null}<Icon name="check" size={14} stroke={3} />{:else}3{/if}</span>
        <div class="grow">
          <h3>Choose the USB drive <span class="muted small">({minGB} GB or larger)</span></h3>
          {#if disks.loading && !disks.data}<p class="muted small">Looking for USB drives…</p>
          {:else if disks.error}<p class="bad small">{disks.error}</p>
          {:else if !disks.data?.length}<p class="muted small">No USB drive found. Plug one in and press Refresh. Internal disks are never shown.</p>
          {:else}
            <div class="disks" role="radiogroup" aria-label="USB drive">
              {#each disks.data as d (d.number)}
                <button role="radio" aria-checked={disk === d.number} class:on={disk === d.number} onclick={() => (disk = d.number)}>
                  <Icon name="package" size={18} />
                  <span><b>{d.name}</b><span class="muted small">Disk {d.number} · {d.sizeGB} GB</span></span>
                </button>
              {/each}
            </div>
            {#if tooSmall}<p class="bad small">This drive is too small. {selectedIso?.name ?? 'This image'} needs at least {minGB} GB.</p>{/if}
          {/if}
        </div>
        <button class="btn ghost" onclick={() => disks.load(true)} disabled={disks.loading}><Icon name="refresh" size={15} /> Refresh</button>
      </li>
    {/if}
  </ol>

  {#if canFlash}
    <div class="go">
      <p class="muted small"><Icon name="alert" size={14} /> Everything on the selected USB drive will be erased.</p>
      <button class="btn danger" disabled={engine.running || !iso || disk === null || tooSmall} onclick={() => (confirm = true)}>
        Create {selectedIso?.name ?? 'USB'}
      </button>
    </div>
  {/if}
</div>

<ConfirmDialog bind:open={confirm} title="Erase {chosen?.name ?? 'USB drive'}?" confirmLabel="Erase and create" danger typeToConfirm={disk !== null ? String(disk) : ''} onConfirm={create}>
  <p>Disk <b>{disk}</b> ({chosen?.name}, {chosen?.sizeGB} GB) will be <b>completely erased</b> and turned into a bootable {selectedIso?.name ?? ''} drive.</p>
  <p>Type the disk number to confirm.</p>
</ConfirmDialog>

<style>
  .steps { list-style: none; margin: 0; padding: 0; display: grid; gap: 10px; }
  .steps li { display: flex; align-items: flex-start; gap: 16px; margin: 0; }
  .n { width: 30px; height: 30px; border-radius: 50%; display: grid; place-items: center; font-weight: 700; font-size: 13px; border: 1.5px solid var(--border-strong); color: var(--muted); flex: none; }
  .n.done { background: var(--success); border-color: var(--success); color: #fff; }
  .grow { flex: 1; min-width: 0; }
  h3 { margin: 4px 0 8px; font-size: 15px; }
  p { margin: 0; }
  .tabs { display: flex; flex-wrap: wrap; gap: 6px; margin-bottom: 10px; }
  .tabs button { height: 30px; padding: 0 12px; border-radius: 999px; border: 1px solid var(--border); background: var(--surface); color: var(--text-2); font: inherit; font-size: 12px; cursor: pointer; }
  .tabs button.on { border-color: var(--accent); background: color-mix(in srgb, var(--accent) 12%, var(--surface)); color: var(--text); font-weight: 600; }
  .iso-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(185px, 1fr)); gap: 8px; }
  .iso-card { display: grid; gap: 3px; text-align: left; padding: 10px 12px; border-radius: var(--r-md); border: 1px solid var(--border); background: var(--surface); color: var(--text); font: inherit; cursor: pointer; }
  .iso-card.on { border-color: var(--accent); background: color-mix(in srgb, var(--accent) 8%, var(--surface)); }
  .iso-detail { margin-top: 10px; display: grid; gap: 8px; }
  .iso-links { display: flex; flex-wrap: wrap; gap: 8px; }
  .path { display: flex; align-items: center; gap: 6px; font-size: 13px; word-break: break-all; }
  .disks { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 8px; }
  .disks button { display: flex; align-items: center; gap: 10px; padding: 10px 14px; border-radius: var(--r-md); border: 1px solid var(--border); background: var(--surface); color: var(--text); font: inherit; text-align: left; cursor: pointer; }
  .disks button span { display: grid; }
  .disks button.on { border-color: var(--accent); background: color-mix(in srgb, var(--accent) 8%, var(--surface)); }
  .bad { color: var(--danger); margin-top: 8px; }
  .go { display: flex; align-items: center; justify-content: space-between; gap: 12px; margin-top: 14px; padding: 14px 18px; border-radius: var(--r-lg); border: 1px solid var(--border); background: var(--surface); }
  .go p { display: flex; align-items: center; gap: 8px; }
</style>
