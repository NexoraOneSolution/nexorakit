<script lang="ts">
  import Icon from '../components/Icon.svelte';
  import AppPicker from '../components/AppPicker.svelte';
  import AppDetailsPanel from '../components/AppDetailsPanel.svelte';
  import { settings } from '../lib/settings.svelte';
  import { engine } from '../lib/engine.svelte';
  import type { CatalogApp } from '../lib/types';

  let { install }: { install: (ids: string[]) => void } = $props();

  let selected = $state<string[]>(settings.selection);
  let inspected = $state<CatalogApp | null>(null);
  $effect(() => { settings.selection = selected; });

  function toggleInList(id: string) {
    selected = selected.includes(id) ? selected.filter((x) => x !== id) : [...selected, id];
  }
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>Install apps</h1>
      <p class="muted">Click any app for details and sources, or tick the box to add it to your list. Everything installs silently from the official source.</p>
    </div>
  </header>

  <AppPicker bind:selected onInspect={(app) => (inspected = app)} />
</div>

<AppDetailsPanel
  bind:app={inspected}
  inList={inspected ? selected.includes(inspected.id) : false}
  onToggleList={toggleInList}
  onInstall={(id) => install([id])}
/>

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
