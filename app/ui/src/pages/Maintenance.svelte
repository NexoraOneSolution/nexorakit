<script lang="ts">
  import Icon from '../components/Icon.svelte';
  import { engine } from '../lib/engine.svelte';

  let { os, run }: { os: string; run: (action: 'cleanup' | 'report' | 'detect', label: string) => void } = $props();

  const items = $derived([
    { action: 'cleanup' as const, icon: 'trash', title: 'Free up space', body: os === 'windows'
        ? 'Removes temp files, the Windows Update cache, thumbnail and browser caches (close your browsers first), and empties the Recycle Bin.'
        : os === 'macos' ? 'Runs brew cleanup, clears user caches and flushes DNS.' : 'Cleans the package cache, old logs and unused Flatpak runtimes.',
      cta: 'Clean up' },
    ...(os === 'windows' ? [{ action: 'report' as const, icon: 'file', title: 'System report', body: 'Creates a branded HTML report with hardware, disk health, battery, installed apps and licence status. Great for customers.', cta: 'Create report' }] : []),
    { action: 'detect' as const, icon: 'cpu', title: 'Check this PC', body: 'Detects the operating system, architecture and package managers NexoraKit can use.', cta: 'Run check' }
  ]);
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>Clean & repair</h1>
      <p class="muted">Safe maintenance tasks. Each one shows exactly what it did in the task panel.</p>
    </div>
  </header>

  <div class="list">
    {#each items as it (it.action)}
      <section class="card row">
        <span class="big"><Icon name={it.icon} size={22} /></span>
        <div class="grow">
          <h3>{it.title}</h3>
          <p class="muted">{it.body}</p>
        </div>
        <button class="btn" disabled={engine.running} onclick={() => run(it.action, it.title)}>{it.cta}</button>
      </section>
    {/each}
  </div>

  {#if os === 'windows'}
    <p class="muted small more"><Icon name="info" size={14} /> Debloat, privacy, repair, driver backup, Wi-Fi backup and the USB maker are available in the NexoraKit console (<code>nexorakit</code> in any terminal). They’re coming to the app next.</p>
  {/if}
</div>

<style>
  .list { display: grid; gap: 10px; }
  .row { display: flex; align-items: center; gap: 16px; margin: 0; }
  .grow { flex: 1; min-width: 0; }
  .big { width: 44px; height: 44px; border-radius: 12px; display: grid; place-items: center; background: var(--surface-2); color: var(--accent); flex: none; }
  h3 { margin: 0 0 2px; font-size: 15px; }
  p { margin: 0; line-height: 1.5; }
  .more { display: flex; gap: 8px; align-items: center; margin-top: 16px; }
  code { font-family: var(--mono); font-size: 12px; background: var(--surface-2); padding: 1px 5px; border-radius: 4px; }
</style>
