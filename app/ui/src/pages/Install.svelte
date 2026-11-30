<script lang="ts">
  import Icon from '../components/Icon.svelte';
  import AppPicker from '../components/AppPicker.svelte';
  import { settings } from '../lib/settings.svelte';
  import { engine } from '../lib/engine.svelte';

  let { install }: { install: (ids: string[]) => void } = $props();

  let selected = $state<string[]>(settings.selection);
  $effect(() => { settings.selection = selected; });
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>Install apps</h1>
      <p class="muted">Pick what you need. Everything installs silently from the official source, and apps you already have are skipped.</p>
    </div>
  </header>

  <AppPicker bind:selected install={install} />
</div>

{#if selected.length}
  <div class="actionbar" role="region" aria-label="Selection">
    <span><b>{selected.length}</b> {selected.length === 1 ? 'app' : 'apps'} selected</span>
    <button class="btn ghost sm" onclick={() => (selected = [])}>Clear</button>
    <span class="spacer"></span>
    <button class="btn primary" disabled={engine.running} onclick={() => install(selected)} title={engine.running ? 'Another task is running' : ''}>
      <Icon name="download" size={16} /> Install {selected.length} {selected.length === 1 ? 'app' : 'apps'}
    </button>
  </div>
{/if}

<style>
</style>
