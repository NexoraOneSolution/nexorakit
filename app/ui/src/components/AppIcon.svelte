<script lang="ts">
  import { catalogIconUrl } from '../lib/catalog.svelte';

  let {
    app,
    size = 36
  }: {
    app: { id: string; name: string; icon?: string };
    size?: number;
  } = $props();

  let failedIcon = $state('');

  function hue() {
    let value = 0;
    for (const ch of app.id) value = (value * 31 + ch.charCodeAt(0)) % 360;
    return value;
  }
</script>

<span class="app-icon" class:signal={app.id === 'signal'} style="--size:{size}px;--h:{hue()}" aria-hidden="true">
  {#if app.icon && failedIcon !== app.icon}
    <img src={catalogIconUrl(app.icon)} alt="" loading="lazy" decoding="async" onerror={() => (failedIcon = app.icon ?? '')} />
  {:else}
    <span class="fallback">{(app.name.match(/[A-Za-z0-9]/)?.[0] ?? '?').toUpperCase()}</span>
  {/if}
</span>

<style>
  .app-icon {
    flex: none;
    width: var(--size);
    height: var(--size);
    display: grid;
    place-items: center;
    overflow: hidden;
    border-radius: 10px;
    color: hsl(var(--h) 70% 96%);
    background: linear-gradient(135deg, hsl(var(--h) 65% 52%), hsl(calc(var(--h) + 40) 60% 42%));
  }
  .app-icon img {
    box-sizing: border-box;
    width: 100%;
    height: 100%;
    padding: 4px;
    border-radius: inherit;
    background: #fff;
    object-fit: contain;
  }
  .app-icon.signal img { background: #3a76f0; }
  .fallback { font-weight: 700; font-size: 16px; }
</style>
