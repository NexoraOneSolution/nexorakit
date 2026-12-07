<script lang="ts">
  import Icon from '../components/Icon.svelte';
  import { ADDONS } from '../lib/addons';
  import { settings } from '../lib/settings.svelte';
  import { toasts } from '../lib/toasts.svelte';
  import type { PageId } from '../lib/types';

  let { go }: { go: (p: PageId) => void } = $props();

  function install(id: string, name: string) {
    settings.setAddon(id, true);
    toasts.push('success', `${name} installed`, 'It is now in the sidebar under Tools.');
  }
  function remove(id: string, name: string) {
    settings.setAddon(id, false);
    toasts.push('info', `${name} removed`, 'You can install it again here at any time.');
  }
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>Add-ons</h1>
      <p class="muted">Extra tools you can add when you need them. Add-ons are part of the signed app, so installing one only switches it on: nothing else is downloaded.</p>
    </div>
  </header>

  <div class="grid">
    {#each ADDONS as a (a.id)}
      {@const on = settings.hasAddon(a.id)}
      <section class="card addon">
        <div class="head">
          <span class="ic"><Icon name={a.icon} size={22} /></span>
          <div class="grow">
            <h3>{a.name} {#if on}<span class="badge">Installed</span>{/if}</h3>
            <p class="muted small">{a.summary}</p>
          </div>
        </div>
        <ul class="small">
          {#each a.features as f (f)}<li><Icon name="check" size={13} stroke={2.6} /> {f}</li>{/each}
        </ul>
        {#if a.internet}<p class="muted small note"><Icon name="info" size={13} /> {a.internet}</p>{/if}
        <div class="row">
          {#if on}
            <button class="btn primary" onclick={() => go(a.page)}>Open</button>
            <button class="btn ghost" onclick={() => remove(a.id, a.name)}>Remove</button>
          {:else}
            <button class="btn primary" onclick={() => install(a.id, a.name)}><Icon name="download" size={15} /> Install</button>
          {/if}
        </div>
      </section>
    {/each}
  </div>
</div>

<style>
  .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(340px, 1fr)); gap: 14px; }
  .addon { display: flex; flex-direction: column; gap: 10px; }
  .head { display: flex; gap: 12px; align-items: flex-start; }
  .ic { width: 42px; height: 42px; border-radius: 12px; display: grid; place-items: center; background: color-mix(in srgb, var(--accent) 14%, var(--surface)); color: var(--accent); flex: none; }
  .grow { flex: 1; }
  h3 { margin: 0 0 2px; font-size: 15px; display: flex; align-items: center; gap: 8px; }
  .badge { font-size: 11px; font-weight: 600; padding: 1px 8px; border-radius: 999px; background: color-mix(in srgb, var(--success) 16%, var(--surface)); color: var(--success); }
  p { margin: 0; line-height: 1.45; }
  ul { list-style: none; padding: 0; margin: 0; display: grid; gap: 5px; }
  li { display: flex; gap: 7px; align-items: flex-start; line-height: 1.4; }
  li :global(svg) { flex: none; margin-top: 2px; color: var(--success); }
  .note { display: flex; gap: 6px; align-items: flex-start; }
  .note :global(svg) { flex: none; margin-top: 2px; }
  .row { display: flex; gap: 8px; margin-top: auto; }
</style>
