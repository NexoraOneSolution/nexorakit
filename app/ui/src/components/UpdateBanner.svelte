<script lang="ts">
  import Icon from './Icon.svelte';
  import { updater } from '../lib/updater.svelte';
  import { engine } from '../lib/engine.svelte';
</script>

{#if !updater.dismissed && (updater.phase === 'available' || updater.phase === 'downloading' || updater.phase === 'ready')}
  <div class="banner" role="status">
    <Icon name="rocket" size={18} />
    {#if updater.phase === 'available'}
      <span><b>NexoraOne Kit {updater.version}</b> is available.</span>
      <span class="spacer"></span>
      <button class="btn primary sm" disabled={engine.running} title={engine.running ? 'Finish the current task first' : ''} onclick={() => updater.install()}>
        Update & restart
      </button>
      <button class="icon-btn" onclick={() => (updater.dismissed = true)} aria-label="Later"><Icon name="x" size={16} /></button>
    {:else if updater.phase === 'downloading'}
      <span>Downloading update… {updater.percent}%</span>
      <span class="mini"><span style="width:{updater.percent}%"></span></span>
    {:else}
      <span>Update installed. Restarting…</span>
    {/if}
  </div>
{/if}

<style>
  .banner {
    display: flex; align-items: center; gap: 10px; padding: 8px 16px; font-size: 13px;
    background: linear-gradient(90deg, color-mix(in srgb, var(--accent) 16%, var(--surface)), var(--surface));
    border-bottom: 1px solid var(--border); color: var(--text); animation: slide var(--t-med) ease;
  }
  .spacer { flex: 1; }
  .mini { flex: 1; max-width: 240px; height: 4px; border-radius: 4px; background: var(--surface-2); overflow: hidden; }
  .mini span { display: block; height: 100%; background: var(--accent); transition: width var(--t-fast); }
  @keyframes slide { from { transform: translateY(-100%); } }
</style>
