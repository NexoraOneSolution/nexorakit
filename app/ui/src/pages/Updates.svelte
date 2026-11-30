<script lang="ts">
  import Icon from '../components/Icon.svelte';
  import { fmtVersion } from '../lib/format';
  import { updater } from '../lib/updater.svelte';
  import { settings } from '../lib/settings.svelte';
  import { engine } from '../lib/engine.svelte';
  import { inTauri } from '../lib/tauri';

  let { version, updateAll }: { version: string; updateAll: () => void } = $props();
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>Updates</h1>
      <p class="muted">Keep your apps and NexoraOne Kit itself up to date.</p>
    </div>
  </header>

  <section class="card row">
    <span class="big"><Icon name="refresh" size={22} /></span>
    <div class="grow">
      <h3>Your apps</h3>
      <p class="muted">Updates every app installed through winget, Homebrew or your Linux package manager, including apps you installed yourself.</p>
    </div>
    <button class="btn primary" disabled={engine.running} onclick={updateAll}><Icon name="refresh" size={16} /> Update all apps</button>
  </section>

  <section class="card row">
    <span class="big"><img src="/logo.png" alt="" width="28" height="28" /></span>
    <div class="grow">
      <h3>NexoraOne Kit <span class="muted small">{fmtVersion(version)}</span></h3>
      {#if updater.phase === 'checking'}
        <p class="muted">Checking for updates…</p>
      {:else if updater.phase === 'available'}
        <p><b>Version {updater.version} is available.</b></p>
        {#if updater.notes}<pre class="notes">{updater.notes}</pre>{/if}
      {:else if updater.phase === 'downloading'}
        <p>Downloading {updater.percent}%…</p>
        <span class="mini"><span style="width:{updater.percent}%"></span></span>
      {:else if updater.phase === 'uptodate'}
        <p class="ok"><Icon name="check" size={14} stroke={2.6} /> You have the latest version.</p>
      {:else if updater.phase === 'error'}
        <p class="err">Update check failed: {updater.error}</p>
      {:else}
        <p class="muted">Updates are signed by NexoraOne Solution and installed only after the signature is verified.</p>
      {/if}
      <label class="switch">
        <input type="checkbox" bind:checked={settings.autoUpdate} />
        <span class="track"><span class="thumb"></span></span>
        Check for NexoraOne Kit updates automatically
      </label>
    </div>
    {#if updater.phase === 'available'}
      <button class="btn primary" disabled={engine.running} onclick={() => updater.install()}><Icon name="rocket" size={16} /> Update & restart</button>
    {:else}
      <button class="btn" disabled={!inTauri || updater.phase === 'checking' || updater.phase === 'downloading'} onclick={() => updater.check(false)}>
        {#if updater.phase === 'checking'}<span class="spinner sm"></span>{:else}<Icon name="search" size={16} />{/if} Check now
      </button>
    {/if}
  </section>
</div>

<style>
  .row { display: flex; align-items: flex-start; gap: 16px; }
  .grow { flex: 1; min-width: 0; }
  .big { width: 44px; height: 44px; border-radius: 12px; display: grid; place-items: center; background: var(--surface-2); color: var(--accent); flex: none; }
  h3 { margin: 0 0 4px; font-size: 15px; }
  p { margin: 0 0 10px; line-height: 1.5; }
  .ok { color: var(--success); display: flex; align-items: center; gap: 6px; }
  .err { color: var(--danger); }
  .notes { white-space: pre-wrap; font-family: inherit; font-size: 13px; color: var(--text-2); background: var(--surface-2); border-radius: var(--r-sm); padding: 10px; max-height: 160px; overflow: auto; margin: 0 0 10px; }
  .mini { display: block; max-width: 320px; height: 5px; border-radius: 4px; background: var(--surface-2); overflow: hidden; margin-bottom: 10px; }
  .mini span { display: block; height: 100%; background: var(--accent); transition: width var(--t-fast); }
</style>
