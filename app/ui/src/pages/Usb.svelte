<script lang="ts">
  import Icon from '../components/Icon.svelte';
  import ConfirmDialog from '../components/ConfirmDialog.svelte';
  import { engine } from '../lib/engine.svelte';
  import { useQuery } from '../lib/loader.svelte';
  import { pickOpenFile } from '../lib/tools';

  interface UsbDisk { number: number; name: string; sizeGB: number; partition: string }

  const disks = useQuery<UsbDisk[]>('usb.list');
  $effect(() => { engine.finishedCount; disks.load(); });

  let iso = $state('');
  let disk = $state<number | null>(null);
  let confirm = $state(false);

  const chosen = $derived(disks.data?.find((d) => d.number === disk));
  const tooSmall = $derived(!!chosen && chosen.sizeGB < 7.5);

  async function chooseIso() {
    const f = await pickOpenFile('Choose a Windows 10/11 ISO', 'Disk image', ['iso']);
    if (f) iso = f;
  }
  function create() {
    if (disk === null) return;
    engine.startTool('usb.create', { iso, disk, confirmDisk: disk }, `Creating Windows USB on disk ${disk}`);
  }
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>Windows USB maker</h1>
      <p class="muted">Create a bootable Windows 10 or 11 installer from an official Microsoft ISO.</p>
    </div>
  </header>

  <ol class="steps">
    <li class="card">
      <span class="n">1</span>
      <div class="grow">
        <h3>Get Windows from Microsoft</h3>
        <p class="muted small">Download the official ISO from Microsoft. NexoraOne Kit never uses unofficial copies.</p>
      </div>
      <button class="btn ghost" disabled={engine.running} onclick={() => engine.startTool('usb.isoPage', {}, 'Opening the Microsoft download page')}><Icon name="external" size={15} /> Microsoft download page</button>
    </li>

    <li class="card">
      <span class="n" class:done={!!iso}>{#if iso}<Icon name="check" size={14} stroke={3} />{:else}2{/if}</span>
      <div class="grow">
        <h3>Choose the ISO file</h3>
        {#if iso}<p class="path"><Icon name="file" size={14} /> {iso}</p>{:else}<p class="muted small">Usually in your Downloads folder.</p>{/if}
      </div>
      <button class="btn" onclick={chooseIso}>{iso ? 'Change' : 'Choose ISO'}</button>
    </li>

    <li class="card">
      <span class="n" class:done={disk !== null}>{#if disk !== null}<Icon name="check" size={14} stroke={3} />{:else}3{/if}</span>
      <div class="grow">
        <h3>Choose the USB drive <span class="muted small">(8 GB or larger)</span></h3>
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
          {#if tooSmall}<p class="bad small">This drive is too small. Windows needs at least 8 GB.</p>{/if}
        {/if}
      </div>
      <button class="btn ghost" onclick={() => disks.load()} disabled={disks.loading}><Icon name="refresh" size={15} /> Refresh</button>
    </li>
  </ol>

  <div class="go">
    <p class="muted small"><Icon name="alert" size={14} /> Everything on the selected USB drive will be erased.</p>
    <button class="btn danger" disabled={engine.running || !iso || disk === null || tooSmall} onclick={() => (confirm = true)}>Create Windows USB</button>
  </div>
</div>

<ConfirmDialog bind:open={confirm} title="Erase {chosen?.name ?? 'USB drive'}?" confirmLabel="Erase and create" danger typeToConfirm={disk !== null ? String(disk) : ''} onConfirm={create}>
  <p>Disk <b>{disk}</b> ({chosen?.name}, {chosen?.sizeGB} GB) will be <b>completely erased</b> and turned into a Windows installer.</p>
  <p>Type the disk number to confirm.</p>
</ConfirmDialog>

<style>
  .steps { list-style: none; margin: 0; padding: 0; display: grid; gap: 10px; }
  .steps li { display: flex; align-items: flex-start; gap: 16px; margin: 0; }
  .n { width: 30px; height: 30px; border-radius: 50%; display: grid; place-items: center; font-weight: 700; font-size: 13px; border: 1.5px solid var(--border-strong); color: var(--muted); flex: none; }
  .n.done { background: var(--success); border-color: var(--success); color: #fff; }
  .grow { flex: 1; min-width: 0; }
  h3 { margin: 4px 0 4px; font-size: 15px; }
  p { margin: 0; }
  .path { display: flex; align-items: center; gap: 6px; font-size: 13px; word-break: break-all; }
  .disks { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 8px; }
  .disks button { display: flex; align-items: center; gap: 10px; padding: 10px 14px; border-radius: var(--r-md); border: 1.5px solid var(--border); background: var(--surface); color: var(--text); font: inherit; cursor: pointer; text-align: left; }
  .disks button span { display: grid; }
  .disks button.on { border-color: var(--danger); background: color-mix(in srgb, var(--danger) 8%, var(--surface)); }
  .bad { color: var(--danger); margin-top: 6px; }
  .go { display: flex; align-items: center; justify-content: flex-end; gap: 16px; margin-top: 16px; }
  .go p { display: flex; align-items: center; gap: 6px; }
</style>
