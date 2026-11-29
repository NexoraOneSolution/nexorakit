<script lang="ts">
  import Icon from './Icon.svelte';
  import { catalog } from '../lib/catalog.svelte';
  import type { PaletteCommand } from '../lib/types';

  let { open = $bindable(false), commands, onInstallApp }: { open?: boolean; commands: PaletteCommand[]; onInstallApp: (id: string) => void } = $props();

  let query = $state('');
  let active = $state(0);
  let inputEl = $state<HTMLInputElement>();

  const results = $derived.by(() => {
    const q = query.trim().toLowerCase();
    const cmds = commands.filter((c) => !q || c.label.toLowerCase().includes(q));
    const apps: PaletteCommand[] = q.length < 2 ? [] : catalog.apps
      .filter((a) => a.name.toLowerCase().includes(q))
      .slice(0, 6)
      .map((a) => ({ id: 'app:' + a.id, label: `Add ${a.name} to my install list`, hint: a.category, icon: 'download', run: () => onInstallApp(a.id) }));
    return [...cmds, ...apps];
  });

  $effect(() => {
    if (open) { query = ''; active = 0; queueMicrotask(() => inputEl?.focus()); }
  });
  $effect(() => { query; active = 0; });

  function onKey(e: KeyboardEvent) {
    if (e.key === 'Escape') { open = false; }
    else if (e.key === 'ArrowDown') { e.preventDefault(); active = Math.min(active + 1, results.length - 1); }
    else if (e.key === 'ArrowUp') { e.preventDefault(); active = Math.max(active - 1, 0); }
    else if (e.key === 'Enter' && results[active]) { e.preventDefault(); results[active].run(); open = false; }
  }
</script>

{#if open}
  <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
  <div class="scrim" onclick={() => (open = false)}>
    <div class="palette" role="dialog" aria-modal="true" aria-label="Command palette" tabindex="-1" onclick={(e) => e.stopPropagation()}>
      <label class="in">
        <Icon name="search" size={18} />
        <input bind:this={inputEl} bind:value={query} onkeydown={onKey} placeholder="Search pages, actions and apps…" aria-label="Search" />
        <kbd>Esc</kbd>
      </label>
      <ul role="listbox">
        {#each results as r, i (r.id)}
          <li role="option" aria-selected={i === active}>
            <button class:active={i === active} onmouseenter={() => (active = i)} onclick={() => { r.run(); open = false; }}>
              <Icon name={r.icon} size={16} /> <span>{r.label}</span>{#if r.hint}<span class="muted small hint">{r.hint}</span>{/if}
            </button>
          </li>
        {:else}
          <li class="none muted">Nothing found</li>
        {/each}
      </ul>
    </div>
  </div>
{/if}

<style>
  .scrim { position: fixed; inset: 0; background: rgb(0 0 0 / 0.35); backdrop-filter: blur(2px); z-index: 150; display: grid; justify-items: center; align-items: start; padding-top: 12vh; animation: fade var(--t-fast) ease; }
  .palette { width: min(560px, 92vw); background: var(--surface-elevated); border: 1px solid var(--border); border-radius: var(--r-lg); box-shadow: var(--shadow-lg); overflow: hidden; animation: pop var(--t-med) cubic-bezier(.2,.9,.3,1.1); }
  .in { display: flex; align-items: center; gap: 10px; padding: 12px 14px; border-bottom: 1px solid var(--border); color: var(--muted); }
  .in input { flex: 1; border: 0; outline: 0; background: transparent; color: var(--text); font: inherit; font-size: 15px; }
  kbd { font-family: var(--mono); font-size: 11px; padding: 2px 6px; border: 1px solid var(--border); border-radius: 4px; }
  ul { list-style: none; margin: 0; padding: 6px; max-height: 50vh; overflow: auto; }
  li button { width: 100%; display: flex; align-items: center; gap: 10px; padding: 9px 10px; border: 0; border-radius: var(--r-sm); background: none; color: var(--text); font: inherit; text-align: left; cursor: pointer; }
  li button.active { background: color-mix(in srgb, var(--accent) 14%, transparent); }
  .hint { margin-left: auto; }
  .none { padding: 16px; text-align: center; }
  @keyframes fade { from { opacity: 0; } }
  @keyframes pop { from { transform: translateY(-6px) scale(0.98); opacity: 0; } }
</style>
