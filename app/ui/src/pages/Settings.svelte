<script lang="ts">
  import Icon from '../components/Icon.svelte';
  import { settings, type ThemeChoice } from '../lib/settings.svelte';

  let { openWizard }: { openWizard: () => void } = $props();

  const themes: { id: ThemeChoice; label: string; icon: string }[] = [
    { id: 'system', label: 'System', icon: 'monitor' },
    { id: 'light', label: 'Light', icon: 'sun' },
    { id: 'dark', label: 'Dark', icon: 'moon' }
  ];
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>Settings</h1>
      <p class="muted">Make NexoraKit work your way.</p>
    </div>
  </header>

  <section class="card">
    <h3>Appearance</h3>
    <div class="seg" role="radiogroup" aria-label="Theme">
      {#each themes as t (t.id)}
        <button role="radio" aria-checked={settings.theme === t.id} class:on={settings.theme === t.id} onclick={() => (settings.theme = t.id)}>
          <Icon name={t.icon} size={16} /> {t.label}
        </button>
      {/each}
    </div>
  </section>

  <section class="card">
    <h3>Updates</h3>
    <label class="switch">
      <input type="checkbox" bind:checked={settings.autoUpdate} />
      <span class="track"><span class="thumb"></span></span>
      Check for NexoraKit updates when the app starts
    </label>
  </section>

  <section class="card">
    <h3>Setup</h3>
    <p class="muted">Run the guided setup again to pick apps for a new purpose.</p>
    <button class="btn" onclick={openWizard}><Icon name="sparkles" size={16} /> Run setup again</button>
  </section>

  <section class="card">
    <h3>Privacy</h3>
    <p class="muted">NexoraKit collects no usage data. The app only connects to GitHub to check for its own updates, and to each app’s official source when you install it.</p>
  </section>
</div>

<style>
  h3 { margin: 0 0 10px; font-size: 15px; }
  p { margin: 0 0 10px; }
  .seg { display: inline-flex; padding: 3px; border-radius: var(--r-md); background: var(--surface-2); gap: 2px; }
  .seg button { display: inline-flex; align-items: center; gap: 6px; height: 32px; padding: 0 14px; border: 0; border-radius: calc(var(--r-md) - 3px); background: transparent; color: var(--text-2); font: inherit; font-size: 13px; cursor: pointer; transition: background var(--t-fast), color var(--t-fast); }
  .seg button.on { background: var(--surface); color: var(--text); box-shadow: var(--shadow-sm); }
</style>
