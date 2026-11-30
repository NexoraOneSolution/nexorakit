<script lang="ts">
  import Icon from '../components/Icon.svelte';
  import ConfirmDialog from '../components/ConfirmDialog.svelte';
  import { engine } from '../lib/engine.svelte';
  import { pickFolder, pickOpenFile, pickSaveFile, query } from '../lib/tools';
  import { settings } from '../lib/settings.svelte';
  import { toasts } from '../lib/toasts.svelte';

  const stamp = () => new Date().toISOString().slice(0, 10);

  // Wi-Fi
  let wifiMode = $state<'backup' | 'restore'>('backup');
  let wifiPw = $state('');
  let wifiPw2 = $state('');
  const wifiPwOk = $derived(wifiMode === 'restore' ? wifiPw.length > 0 : wifiPw.length >= 8 && wifiPw === wifiPw2);

  async function wifiGo() {
    if (wifiMode === 'backup') {
      const file = await pickSaveFile('Save encrypted Wi-Fi backup', `NexoraOne Kit-WiFi-${stamp()}.nkwifi`, 'NexoraOne Kit Wi-Fi backup', ['nkwifi']);
      if (!file) return;
      await engine.startTool('wifi.backup', { file, password: wifiPw }, 'Backing up Wi-Fi networks');
    } else {
      const file = await pickOpenFile('Choose a Wi-Fi backup', 'NexoraOne Kit Wi-Fi backup', ['nkwifi']);
      if (!file) return;
      await engine.startTool('wifi.restore', { file, password: wifiPw }, 'Restoring Wi-Fi networks');
    }
    wifiPw = ''; wifiPw2 = '';
  }

  // Drivers
  async function driversBackup() {
    const folder = await pickFolder('Choose where to save the driver backup');
    if (folder) engine.startTool('drivers.backup', { folder: `${folder}\\NexoraOne Kit-Drivers-${stamp()}` }, 'Backing up drivers');
  }
  let driverRestoreFolder = $state('');
  let confirmDrivers = $state(false);
  async function driversRestorePick() {
    const folder = await pickFolder('Choose a NexoraOne Kit driver backup folder');
    if (folder) { driverRestoreFolder = folder; confirmDrivers = true; }
  }

  // PC Profile (.nkprofile)
  interface ProfilePart {
    id: string;
    label: string;
    file: string;
    sha256: string;
    sizeBytes: number;
    encrypted: boolean;
    summary: string;
    valid: boolean;
    error?: string;
    appIds?: string[];
  }
  interface ProfileManifest {
    valid: boolean;
    error?: string;
    version: string;
    createdAt: string;
    computerName: string;
    profileDir: string;
    appIds?: string[];
    parts: ProfilePart[];
  }

  let profMode = $state<'export' | 'import'>('export');
  let profPw = $state('');
  let profName = $state(`NexoraOne-Profile-${stamp()}`);
  let profInspectFolder = $state('');
  let profManifest = $state<ProfileManifest | null>(null);
  let profInspecting = $state(false);
  let profSelected = $state<string[]>([]);
  let profImportPw = $state('');
  let confirmProfileImport = $state(false);

  const profExportPwOk = $derived(profPw.length === 0 || profPw.length >= 8);
  const profNeedsWifiPw = $derived(profSelected.includes('wifi'));
  const profImportOk = $derived(
    !!profManifest &&
    profManifest.valid &&
    profSelected.length > 0 &&
    (!profNeedsWifiPw || profImportPw.length >= 8)
  );

  async function profileExport() {
    if (!profExportPwOk) {
      toasts.push('error', 'Wi-Fi password must be at least 8 characters (or leave blank to skip Wi-Fi).');
      return;
    }
    const parent = await pickFolder('Choose where to save your .nkprofile folder');
    if (!parent) return;
    const cleanName = (profName.trim() || `NexoraOne-Profile-${stamp()}`).replace(/\.nkprofile$/i, '');
    const folder = `${parent}\\${cleanName}.nkprofile`;
    await engine.startTool('profile.export', {
      folder,
      password: profPw || undefined,
      settings: {
        theme: settings.theme,
        startPage: settings.startPage,
        hiddenPages: settings.hiddenPages,
      },
    }, 'Exporting PC profile');
    profPw = '';
  }

  async function profileInspectPick() {
    const folder = await pickFolder('Choose a .nkprofile folder to inspect');
    if (!folder) return;
    profInspectFolder = folder;
    profInspecting = true;
    profManifest = null;
    profSelected = [];
    try {
      const m = await query<ProfileManifest>('profile.inspect', { folder });
      profManifest = m;
      profSelected = m.parts.filter((p) => p.valid).map((p) => p.id);
    } catch (e) {
      toasts.push('error', e instanceof Error ? e.message : String(e));
    } finally {
      profInspecting = false;
    }
  }

  function toggleProfilePart(id: string) {
    profSelected = profSelected.includes(id)
      ? profSelected.filter((x) => x !== id)
      : [...profSelected, id];
  }

  async function profileImportGo() {
    if (!profInspectFolder || profSelected.length === 0) return;
    await engine.startTool('profile.import', {
      folder: profInspectFolder,
      parts: profSelected,
      password: profNeedsWifiPw ? profImportPw : undefined,
    }, 'Importing PC profile');
    profImportPw = '';
  }

  // Migration
  const allFolders = ['Desktop', 'Documents', 'Downloads', 'Pictures', 'Videos', 'Music'];
  let migMode = $state<'create' | 'restore'>('create');
  let folders = $state<string[]>(['Desktop', 'Documents', 'Downloads', 'Pictures']);
  let incl = $state({ bookmarks: true, apps: true, drivers: false, wallpaper: true });
  let migWifi = $state('');
  let restoreApps = $state(true);
  let restoreDrivers = $state(false);
  let confirmMigRestore = $state(false);
  let migRestoreFolder = $state('');

  function toggleFolder(f: string) {
    folders = folders.includes(f) ? folders.filter((x) => x !== f) : [...folders, f];
  }
  async function migCreate() {
    if (migWifi && migWifi.length < 8) { toasts.push('warning', 'Wi-Fi password too short', 'Use at least 8 characters, or leave it empty to skip Wi-Fi.'); return; }
    const folder = await pickFolder('Choose a USB drive or folder for the migration pack');
    if (!folder) return;
    engine.startTool('migration.create', { folder: `${folder}\\NexoraOne Kit-Migration-${stamp()}`, folders, ...incl, wifiPassword: migWifi || null }, 'Creating migration pack');
    migWifi = '';
  }
  async function migRestorePick() {
    const folder = await pickFolder('Choose a NexoraOne Kit migration pack folder');
    if (folder) { migRestoreFolder = folder; confirmMigRestore = true; }
  }
  function migRestore() {
    engine.startTool('migration.restore', { folder: migRestoreFolder, wifiPassword: migWifi || null, apps: restoreApps, drivers: restoreDrivers }, 'Restoring migration pack');
    migWifi = '';
  }
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>Backup & restore</h1>
      <p class="muted">Keep drivers, Wi-Fi networks and your files safe, and move everything to a new PC.</p>
    </div>
  </header>

  <section class="card">
    <h3><Icon name="package" size={16} /> Move to a new PC</h3>
    <div class="seg" role="tablist">
      <button role="tab" aria-selected={migMode === 'create'} class:on={migMode === 'create'} onclick={() => (migMode = 'create')}>On the old PC</button>
      <button role="tab" aria-selected={migMode === 'restore'} class:on={migMode === 'restore'} onclick={() => (migMode = 'restore')}>On the new PC</button>
    </div>
    {#if migMode === 'create'}
      <p class="muted small hint">Copies your folders, browser bookmarks, the list of installed apps, wallpaper and (optionally) drivers and Wi-Fi to a USB drive or folder. Every file is checked after copying.</p>
      <div class="chips">
        {#each allFolders as f (f)}
          <button class="chip2" class:on={folders.includes(f)} role="checkbox" aria-checked={folders.includes(f)} onclick={() => toggleFolder(f)}><Icon name="check" size={12} stroke={3} /> {f}</button>
        {/each}
      </div>
      <div class="opts">
        <label><input type="checkbox" bind:checked={incl.bookmarks} /> Browser bookmarks</label>
        <label><input type="checkbox" bind:checked={incl.apps} /> List of installed apps</label>
        <label><input type="checkbox" bind:checked={incl.wallpaper} /> Wallpaper</label>
        <label><input type="checkbox" bind:checked={incl.drivers} /> Drivers</label>
      </div>
      <label class="field">Wi-Fi networks (optional): set a password to include them, encrypted
        <input type="password" bind:value={migWifi} placeholder="At least 8 characters, or leave empty" autocomplete="new-password" />
      </label>
      <button class="btn primary" disabled={engine.running || folders.length === 0} onclick={migCreate}><Icon name="download" size={15} /> Choose destination & create</button>
    {:else}
      <p class="muted small hint">Restores files and settings from a migration pack, and can reinstall the same apps through NexoraOne Kit.</p>
      <div class="opts">
        <label><input type="checkbox" bind:checked={restoreApps} /> Reinstall the same apps</label>
        <label><input type="checkbox" bind:checked={restoreDrivers} /> Restore drivers</label>
      </div>
      <label class="field">Wi-Fi password (if the pack includes Wi-Fi)
        <input type="password" bind:value={migWifi} autocomplete="off" />
      </label>
      <button class="btn primary" disabled={engine.running} onclick={migRestorePick}><Icon name="refresh" size={15} /> Choose pack & restore</button>
    {/if}
  </section>

  <div class="cols">
    <section class="card">
      <h3><Icon name="save" size={16} /> PC Profile (<code>.nkprofile</code>)</h3>
      <div class="seg" role="tablist">
        <button role="tab" aria-selected={profMode === 'export'} class:on={profMode === 'export'} onclick={() => profMode = 'export'}>Export</button>
        <button role="tab" aria-selected={profMode === 'import'} class:on={profMode === 'import'} onclick={() => profMode = 'import'}>Import</button>
      </div>
      {#if profMode === 'export'}
        <p class="muted small hint">Exports installed apps, applied tweaks, power mode, DNS preset, NexoraOne Kit settings, and (optionally) encrypted Wi-Fi networks with SHA-256 verification.</p>
        <label class="field">Profile name<input type="text" bind:value={profName} placeholder="NexoraOne-Profile" /></label>
        <label class="field">Wi-Fi password (optional)<input type="password" bind:value={profPw} autocomplete="new-password" placeholder="Leave blank to skip Wi-Fi, or 8+ chars" /></label>
        {#if profPw && profPw.length < 8}<span class="bad small">Wi-Fi password must be at least 8 characters</span>{/if}
        <button class="btn" disabled={engine.running || !profExportPwOk} onclick={profileExport}><Icon name="download" size={15} /> Choose folder &amp; export</button>
      {:else}
        <p class="muted small hint">Inspects <code>manifest.json</code>, verifies every file’s SHA-256 hash, and lets you choose which parts to apply.</p>
        <button class="btn ghost" disabled={engine.running || profInspecting} onclick={profileInspectPick}>
          {profInspecting ? 'Verifying hashes...' : 'Choose .nkprofile folder'}
        </button>
        {#if profManifest}
          <div class="prof-meta small">
            <div><strong>{profManifest.computerName || 'Unknown PC'}</strong> &middot; {profManifest.createdAt ? profManifest.createdAt.slice(0, 10) : ''}</div>
            {#if profManifest.valid}
              <span class="ok">SHA-256 verified</span>
            {:else}
              <span class="bad">{profManifest.error || 'Verification failed'}</span>
            {/if}
          </div>
          <div class="chips">
            {#each profManifest.parts as part}
              <button type="button" class="chip2" class:on={profSelected.includes(part.id)} disabled={!part.valid} onclick={() => toggleProfilePart(part.id)} title={part.summary}>
                <Icon name="check" size={13} /> {part.label}
              </button>
            {/each}
          </div>
          {#if profNeedsWifiPw}
            <label class="field">Wi-Fi backup password<input type="password" bind:value={profImportPw} autocomplete="off" placeholder="Enter password used during export" /></label>
          {/if}
          <button class="btn" disabled={engine.running || !profImportOk} onclick={() => confirmProfileImport = true}>
            Import selected ({profSelected.length})
          </button>
        {/if}
      {/if}
    </section>

    <section class="card">
      <h3><Icon name="globe" size={16} /> Wi-Fi networks</h3>
      <div class="seg" role="tablist">
        <button role="tab" aria-selected={wifiMode === 'backup'} class:on={wifiMode === 'backup'} onclick={() => { wifiMode = 'backup'; wifiPw = ''; wifiPw2 = ''; }}>Back up</button>
        <button role="tab" aria-selected={wifiMode === 'restore'} class:on={wifiMode === 'restore'} onclick={() => { wifiMode = 'restore'; wifiPw = ''; wifiPw2 = ''; }}>Restore</button>
      </div>
      <p class="muted small hint">{wifiMode === 'backup' ? 'Saves every Wi-Fi network and its password in an encrypted file. Without your password the file is useless.' : 'Adds the Wi-Fi networks from an encrypted backup to this PC.'}</p>
      <label class="field">Password<input type="password" bind:value={wifiPw} autocomplete={wifiMode === 'backup' ? 'new-password' : 'off'} placeholder={wifiMode === 'backup' ? 'At least 8 characters' : ''} /></label>
      {#if wifiMode === 'backup'}<label class="field">Repeat password<input type="password" bind:value={wifiPw2} autocomplete="new-password" /></label>
        {#if wifiPw2 && wifiPw !== wifiPw2}<span class="bad small">Passwords don’t match</span>{/if}{/if}
      <button class="btn" disabled={engine.running || !wifiPwOk} onclick={wifiGo}>{wifiMode === 'backup' ? 'Choose file & back up' : 'Choose backup & restore'}</button>
    </section>

    <section class="card">
      <h3><Icon name="cpu" size={16} /> Drivers</h3>
      <p class="muted small hint">Back up all third-party drivers before reinstalling Windows, then restore them in one go.</p>
      <div class="stack">
        <button class="btn" disabled={engine.running} onclick={driversBackup}><Icon name="download" size={15} /> Back up drivers</button>
        <button class="btn" disabled={engine.running} onclick={driversRestorePick}><Icon name="refresh" size={15} /> Restore from backup</button>
        <button class="btn ghost" disabled={engine.running} onclick={() => engine.startTool('drivers.optional', {}, 'Opening optional driver updates')}><Icon name="external" size={15} /> Optional driver updates</button>
      </div>
    </section>
  </div>
</div>

<ConfirmDialog bind:open={confirmDrivers} title="Restore drivers?" confirmLabel="Restore" onConfirm={() => engine.startTool('drivers.restore', { folder: driverRestoreFolder }, 'Restoring drivers')}>
  <p>Installs every driver found in:</p><p><code>{driverRestoreFolder}</code></p><p>Only use backups you made yourself with NexoraOne Kit.</p>
</ConfirmDialog>
<ConfirmDialog bind:open={confirmMigRestore} title="Restore this migration pack?" confirmLabel="Restore" onConfirm={migRestore}>
  <p>Files from <code>{migRestoreFolder}</code> are copied into your folders.</p>
  <p><b>If a file with the same name already exists and is different, it is replaced by the copy from the pack.</b> Other files in your folders are not touched.</p>
</ConfirmDialog>

<ConfirmDialog bind:open={confirmProfileImport} title="Import PC profile?" confirmLabel="Import" onConfirm={profileImportGo}>
  <p>Applies <strong>{profSelected.length}</strong> SHA-256 verified part(s) from:</p>
  <p><code>{profInspectFolder}</code></p>
  {#if profSelected.includes('apps') && profManifest?.appIds && profManifest.appIds.length > 0}
    <p class="small"><strong>Winget packages to install ({profManifest.appIds.length}):</strong></p>
    <p class="small muted"><code>{profManifest.appIds.join(', ')}</code></p>
  {/if}
  <p>A System Restore point is created first.</p>
</ConfirmDialog>

<style>
  h3 { display: flex; align-items: center; gap: 8px; margin: 0 0 10px; font-size: 15px; }
  .hint { margin: 8px 0 10px; line-height: 1.45; }
  .seg { display: inline-flex; padding: 3px; border-radius: var(--r-md); background: var(--surface-2); gap: 2px; }
  .seg button { height: 30px; padding: 0 12px; border: 0; border-radius: calc(var(--r-md) - 3px); background: none; color: var(--text-2); font: inherit; font-size: 13px; cursor: pointer; }
  .seg button.on { background: var(--surface); color: var(--text); font-weight: 600; box-shadow: var(--shadow-sm); }
  .chips { display: flex; flex-wrap: wrap; gap: 6px; margin-bottom: 10px; }
  .chip2 { display: inline-flex; align-items: center; gap: 6px; height: 32px; padding: 0 12px; border-radius: 999px; border: 1px solid var(--border); background: var(--surface); color: var(--muted); font: inherit; font-size: 13px; cursor: pointer; transition: all var(--t-fast); }
  .chip2 :global(.icon) { opacity: 0; }
  .chip2.on { border-color: var(--accent); color: var(--text); background: color-mix(in srgb, var(--accent) 9%, var(--surface)); }
  .chip2.on :global(.icon) { opacity: 1; color: var(--accent); }
  .opts { display: flex; flex-wrap: wrap; gap: 8px 18px; margin-bottom: 12px; font-size: 13px; }
  .opts label { display: inline-flex; align-items: center; gap: 6px; cursor: pointer; }
  .field { display: grid; gap: 6px; font-size: 13px; color: var(--text-2); margin-bottom: 12px; max-width: 420px; }
  .field input { height: 36px; padding: 0 10px; border-radius: var(--r-md); border: 1px solid var(--border-strong); background: var(--surface); color: var(--text); font: inherit; }
  .field input:focus { outline: none; border-color: var(--accent); box-shadow: 0 0 0 3px var(--ring); }
  .cols { display: grid; grid-template-columns: repeat(auto-fit, minmax(320px, 1fr)); gap: 10px; }
  .cols .card { margin: 0; }
  .stack { display: grid; gap: 8px; justify-items: start; }
  .bad { color: var(--danger); display: block; margin: -6px 0 10px; }
  .ok { color: var(--ok, #16a34a); font-weight: 600; }
  .prof-meta { margin: 10px 0 8px; display: flex; justify-content: space-between; align-items: center; gap: 8px; }
  code { font-family: var(--mono); font-size: 12px; word-break: break-all; }
  input[type='checkbox'] { accent-color: var(--accent); width: 16px; height: 16px; }
</style>
