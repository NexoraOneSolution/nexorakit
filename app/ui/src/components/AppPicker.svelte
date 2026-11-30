<script lang="ts">
  import Icon, { CATEGORY_ICONS, PRESET_ICONS } from './Icon.svelte';
  import { catalog } from '../lib/catalog.svelte';
  import type { CatalogApp } from '../lib/types';

  let {
    selected = $bindable<string[]>([]),
    compact = false,
    onInspect
  }: {
    selected?: string[];
    compact?: boolean;
    onInspect?: (app: CatalogApp) => void;
  } = $props();

  let query = $state('');
  let category = $state<string>('All');

  const selectedSet = $derived(new Set(selected));

  const filtered = $derived.by(() => {
    const q = query.trim().toLowerCase();
    return catalog.apps.filter((a) => {
      if (category === 'Selected') { if (!selectedSet.has(a.id)) return false; }
      else if (category !== 'All' && a.category !== category) return false;
      if (!q) return true;
      return a.name.toLowerCase().includes(q) || a.id.includes(q) || (a.description ?? '').toLowerCase().includes(q) || (a.publisher ?? '').toLowerCase().includes(q);
    });
  });

  const counts = $derived.by(() => {
    const m = new Map<string, number>();
    for (const a of catalog.apps) m.set(a.category, (m.get(a.category) ?? 0) + 1);
    return m;
  });

  function toggle(id: string) {
    selected = selectedSet.has(id) ? selected.filter((x) => x !== id) : [...selected, id];
  }

  function addPreset(ids: string[]) {
    const next = new Set(selected);
    for (const id of ids) next.add(id);
    selected = [...next];
  }

  function selectVisible(on: boolean) {
    const ids = filtered.map((a) => a.id);
    if (on) addPreset(ids);
    else { const drop = new Set(ids); selected = selected.filter((x) => !drop.has(x)); }
  }

  const allVisibleSelected = $derived(filtered.length > 0 && filtered.every((a) => selectedSet.has(a.id)));

  // Stable, pleasant avatar colour per app.
  function hue(app: CatalogApp) {
    let h = 0;
    for (const ch of app.id) h = (h * 31 + ch.charCodeAt(0)) % 360;
    return h;
  }
</script>

<div class="picker" class:compact>
  <div class="toolbar">
    <label class="search">
      <Icon name="search" size={16} />
      <input type="search" placeholder="Search {catalog.apps.length} apps…" bind:value={query} aria-label="Search apps" />
      {#if query}<button class="icon-btn" onclick={() => (query = '')} aria-label="Clear search"><Icon name="x" size={14} /></button>{/if}
    </label>
    {#if !compact && catalog.presets.length}
      <div class="presets" aria-label="Add a ready-made set">
        <span class="muted small">Quick add:</span>
        {#each catalog.presets as p (p.id)}
          <button class="chip" onclick={() => addPreset(p.apps)} title={p.description}>
            <Icon name={PRESET_ICONS[p.id] ?? 'package'} size={14} /> {p.name}
          </button>
        {/each}
      </div>
    {/if}
  </div>

  <div class="cats" role="tablist" aria-label="Categories">
    <button role="tab" class="cat" class:on={category === 'All'} aria-selected={category === 'All'} onclick={() => (category = 'All')}>
      All <span class="count">{catalog.apps.length}</span>
    </button>
    {#if selected.length}
      <button role="tab" class="cat accent" class:on={category === 'Selected'} aria-selected={category === 'Selected'} onclick={() => (category = 'Selected')}>
        <Icon name="check" size={14} /> Selected <span class="count">{selected.length}</span>
      </button>
    {/if}
    {#each catalog.categories as c (c)}
      <button role="tab" class="cat" class:on={category === c} aria-selected={category === c} onclick={() => (category = c)}>
        <Icon name={CATEGORY_ICONS[c] ?? 'package'} size={14} /> {c} <span class="count">{counts.get(c)}</span>
      </button>
    {/each}
  </div>

  <div class="listhead">
    <span class="muted small">{filtered.length} {filtered.length === 1 ? 'app' : 'apps'}</span>
    {#if filtered.length}
      <button class="link small" onclick={() => selectVisible(!allVisibleSelected)}>
        {allVisibleSelected ? 'Unselect these' : 'Select these'}
      </button>
    {/if}
  </div>

  {#if catalog.loading}
    <div class="grid">
      {#each Array(9) as _, i (i)}<div class="card skeleton"></div>{/each}
    </div>
  {:else if catalog.error}
    <div class="empty"><Icon name="alert" size={22} /><p>Could not load the app list.</p><p class="muted small">{catalog.error}</p></div>
  {:else if filtered.length === 0}
    <div class="empty"><Icon name="search" size={22} /><p>No apps match “{query}”.</p></div>
  {:else}
    <div class="grid">
      {#each filtered as app (app.id)}
        {@const on = selectedSet.has(app.id)}
        {#if onInspect}
          <div class="card app" class:on>
            <button type="button" class="card-open" onclick={() => onInspect(app)} title="View details for {app.name}">
              <span class="avatar" style="--h:{hue(app)}">{(app.name.match(/[A-Za-z0-9]/)?.[0] ?? '?').toUpperCase()}</span>
              <span class="meta">
                <span class="name">{app.name}</span>
                <span class="desc">{app.description ?? app.category}</span>
              </span>
            </button>
            <button
              type="button"
              class="tick"
              role="checkbox"
              aria-checked={on}
              aria-label="{on ? 'Remove' : 'Add'} {app.name}"
              onclick={() => toggle(app.id)}
            >
              <Icon name="check" size={14} stroke={2.6} />
            </button>
          </div>
        {:else}
          <button class="card app" class:on role="checkbox" aria-checked={on} onclick={() => toggle(app.id)} title={app.description}>
            <span class="avatar" style="--h:{hue(app)}">{(app.name.match(/[A-Za-z0-9]/)?.[0] ?? '?').toUpperCase()}</span>
            <span class="meta">
              <span class="name">{app.name}</span>
              <span class="desc">{app.description ?? app.category}</span>
            </span>
            <span class="tick" aria-hidden="true"><Icon name="check" size={14} stroke={2.6} /></span>
          </button>
        {/if}
      {/each}
    </div>
  {/if}
</div>

<style>
  .picker { display: flex; flex-direction: column; gap: 12px; min-height: 0; }
  .toolbar { display: flex; flex-wrap: wrap; gap: 10px 16px; align-items: center; }
  .search {
    flex: 1 1 280px; display: flex; align-items: center; gap: 8px; padding: 0 10px; height: 38px;
    background: var(--surface-2); border: 1px solid var(--border); border-radius: var(--r-md); color: var(--muted);
    transition: border-color var(--t-fast), box-shadow var(--t-fast);
  }
  .search:focus-within { border-color: var(--accent); box-shadow: 0 0 0 3px var(--ring); }
  .search input { flex: 1; border: 0; outline: 0; background: transparent; color: var(--text); font: inherit; }
  .search input::-webkit-search-cancel-button { display: none; }
  .presets { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
  .cats { display: flex; flex-wrap: wrap; gap: 6px; }
  .cat {
    display: inline-flex; align-items: center; gap: 6px; white-space: nowrap; height: 32px; padding: 0 12px;
    border-radius: 999px; border: 1px solid var(--border); background: transparent; color: var(--text-2);
    font: inherit; font-size: 13px; cursor: pointer; transition: background var(--t-fast), color var(--t-fast), border-color var(--t-fast);
  }
  .cat:hover { background: var(--surface-2); color: var(--text); }
  .cat.on { background: var(--text); color: var(--bg); border-color: var(--text); }
  .cat.accent:not(.on) { color: var(--accent); border-color: color-mix(in srgb, var(--accent) 40%, transparent); }
  .count { font-size: 11px; opacity: 0.7; font-variant-numeric: tabular-nums; }
  .listhead { display: flex; justify-content: space-between; align-items: center; }
  .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(250px, 1fr)); gap: 8px; }
  .compact .grid { grid-template-columns: repeat(auto-fill, minmax(220px, 1fr)); }
  .card.app {
    position: relative; display: flex; align-items: center; gap: 12px; text-align: left; padding: 12px; min-height: 66px;
    background: var(--surface); border: 1px solid var(--border); border-radius: var(--r-md); color: var(--text);
    font: inherit; cursor: pointer; transition: border-color var(--t-fast), background var(--t-fast), transform var(--t-fast);
  }
  .card.app:hover { border-color: var(--border-strong); background: var(--surface-2); }
  .card.app:active { transform: scale(0.985); }
  .card.app.on { border-color: var(--accent); background: color-mix(in srgb, var(--accent) 9%, var(--surface)); }
  .card-open {
    flex: 1; min-width: 0; display: flex; align-items: center; gap: 12px;
    background: transparent; border: 0; padding: 0; color: inherit; font: inherit; text-align: left; cursor: pointer;
  }
  .tick { background: transparent; cursor: pointer; }
  .avatar {
    flex: none; width: 36px; height: 36px; border-radius: 10px; display: grid; place-items: center; font-weight: 700; font-size: 16px;
    color: hsl(var(--h) 70% 96%); background: linear-gradient(135deg, hsl(var(--h) 65% 52%), hsl(calc(var(--h) + 40) 60% 42%));
  }
  .meta { display: flex; flex-direction: column; min-width: 0; gap: 2px; }
  .name { font-weight: 600; font-size: 14px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .desc { font-size: 12px; color: var(--muted); display: -webkit-box; -webkit-line-clamp: 2; line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; }
  .tick {
    margin-left: auto; flex: none; width: 20px; height: 20px; border-radius: 6px; display: grid; place-items: center;
    border: 1.5px solid var(--border-strong); color: transparent; transition: all var(--t-fast);
  }
  .on .tick { background: var(--accent); border-color: var(--accent); color: #fff; }
  .skeleton { height: 66px; border-radius: var(--r-md); background: linear-gradient(90deg, var(--surface) 25%, var(--surface-2) 50%, var(--surface) 75%); background-size: 200% 100%; animation: shimmer 1.2s infinite; }
  .empty { display: grid; justify-items: center; gap: 4px; padding: 48px 0; color: var(--muted); text-align: center; }
  .empty p { margin: 0; }
  @keyframes shimmer { to { background-position: -200% 0; } }
</style>
