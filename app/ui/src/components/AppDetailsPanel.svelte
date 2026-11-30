<script lang="ts">
  import AppIcon from './AppIcon.svelte';
  import Icon from './Icon.svelte';
  import { catalog } from '../lib/catalog.svelte';
  import { engine } from '../lib/engine.svelte';
  import { openExternal } from '../lib/tauri';
  import type { CatalogApp } from '../lib/types';

  let {
    app = $bindable<CatalogApp | null>(null),
    inList = false,
    onToggleList,
    onInstall
  }: {
    app?: CatalogApp | null;
    inList?: boolean;
    onToggleList: (id: string) => void;
    onInstall: (id: string) => void;
  } = $props();

  let panelEl = $state<HTMLElement>();
  let openerEl: HTMLElement | null = null;

  interface SourceEntry {
    key: string;
    label: string;
    osLabel: string;
    value: string;
  }

  const sources = $derived.by((): SourceEntry[] => {
    if (!app) return [];
    const list: SourceEntry[] = [];
    if (app.winget)  list.push({ key: 'winget',  label: 'winget',     osLabel: 'Windows',     value: app.winget });
    if (app.choco)   list.push({ key: 'choco',   label: 'Chocolatey', osLabel: 'Windows',     value: app.choco });
    if (app.direct?.url) list.push({ key: 'direct', label: 'Direct URL', osLabel: 'Vendor', value: app.direct.url });
    if (app.brew)    list.push({ key: 'brew',    label: 'Homebrew',   osLabel: 'macOS',       value: app.brew });
    if (app.apt)     list.push({ key: 'apt',     label: 'APT',        osLabel: 'Linux',       value: app.apt });
    if (app.dnf)     list.push({ key: 'dnf',     label: 'DNF',        osLabel: 'Linux',       value: app.dnf });
    if (app.pacman)  list.push({ key: 'pacman',  label: 'pacman',     osLabel: 'Linux',       value: app.pacman });
    if (app.flatpak) list.push({ key: 'flatpak', label: 'Flatpak',    osLabel: 'Linux',       value: app.flatpak });
    return list;
  });

  // Windows and macOS have explicit package-source priorities; Linux uses the system package manager.
  const bestSourceKey = $derived.by((): string => {
    if (!app) return '';
    const os = catalog.os;
    if (os === 'windows') {
      if (app.winget) return 'winget';
      if (app.choco) return 'choco';
      if (app.direct?.url) return 'direct';
    } else if (os === 'macos') {
      if (app.brew) return 'brew';
      if (app.direct?.url) return 'direct';
    }
    return '';
  });

  function close() {
    app = null;
    queueMicrotask(() => openerEl?.focus());
  }

  $effect(() => {
    if (app) {
      openerEl = document.activeElement instanceof HTMLElement ? document.activeElement : null;
      queueMicrotask(() => {
        const first = panelEl?.querySelector<HTMLElement>('button, a[href], [tabindex]:not([tabindex="-1"])');
        first?.focus();
      });
    }
  });

  function handleKeydown(e: KeyboardEvent) {
    if (e.key === 'Escape') {
      e.preventDefault();
      close();
      return;
    }
    if (e.key === 'Tab' && panelEl) {
      const focusable = [...panelEl.querySelectorAll<HTMLElement>('button:not([disabled]), a[href], input:not([disabled]), [tabindex]:not([tabindex="-1"])')];
      if (focusable.length === 0) return;
      const first = focusable[0];
      const last = focusable[focusable.length - 1];
      if (e.shiftKey && document.activeElement === first) {
        e.preventDefault();
        last.focus();
      } else if (!e.shiftKey && document.activeElement === last) {
        e.preventDefault();
        first.focus();
      }
    }
  }
</script>

{#if app}
  <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
  <div class="drawer-scrim" onclick={close}>
    <div
      class="drawer"
      bind:this={panelEl}
      role="dialog"
      aria-modal="true"
      aria-labelledby="app-detail-title"
      tabindex="-1"
      onclick={(e) => e.stopPropagation()}
      onkeydown={handleKeydown}
    >
      <div class="drawer-head">
        <div class="app-heading">
          <AppIcon app={app} size={48} />
          <div class="app-heading-text">
            <span class="cat-pill">{app.category}</span>
            <h2 id="app-detail-title">{app.name}</h2>
            {#if app.publisher}
              <p class="muted small">by {app.publisher}</p>
            {/if}
          </div>
        </div>
        <button class="icon-btn" onclick={close} aria-label="Close app details">
          <Icon name="x" size={18} />
        </button>
      </div>

      {#if app.description}
        <p class="desc">{app.description}</p>
      {/if}

      <dl class="facts">
        <div>
          <dt>Publisher</dt>
          <dd>{app.publisher ?? 'Official vendor'}</dd>
        </div>
        <div>
          <dt>Licence</dt>
          <dd>{app.license ?? 'See vendor site'}</dd>
        </div>
        {#if app.homepage}
          {@const homepage = app.homepage}
          <div class="full">
            <dt>Homepage</dt>
            <dd>
              <button class="ext-link" type="button" onclick={() => openExternal(homepage)}>
                {homepage} <Icon name="external" size={13} />
              </button>
            </dd>
          </div>
        {/if}
      </dl>

      <section class="sources-sec" aria-label="Install sources">
        <div class="sources-heading">
          <h3>Sources by OS</h3>
          {#if catalog.os === 'linux'}
            <span class="best-badge">Uses your system package manager</span>
          {/if}
        </div>
        {#if sources.length === 0}
          <p class="muted small">No package sources listed.</p>
        {:else}
          <ul class="source-list">
            {#each sources as s (s.key)}
              <li class="source-row" class:best={s.key === bestSourceKey}>
                <div class="source-top">
                  <span class="source-name">{s.label}</span>
                  <span class="os-tag">{s.osLabel}</span>
                  {#if s.key === bestSourceKey}
                    <span class="best-badge">Best for your system</span>
                  {/if}
                </div>
                <code class="source-val">{s.value}</code>
              </li>
            {/each}
          </ul>
        {/if}
      </section>

      <div class="drawer-foot">
        <button class="btn" class:selected-btn={inList} onclick={() => app && onToggleList(app.id)}>
          <Icon name={inList ? 'check' : 'package'} size={16} />
          {inList ? 'Added to list' : 'Add to list'}
        </button>
        <button
          class="btn primary"
          disabled={engine.running}
          title={engine.running ? 'Another task is running' : ''}
          onclick={() => {
            if (!app) return;
            const id = app.id;
            close();
            onInstall(id);
          }}
        >
          <Icon name="download" size={16} /> Install
        </button>
      </div>
    </div>
  </div>
{/if}

<style>
  .drawer-scrim {
    position: fixed;
    inset: 0;
    z-index: 150;
    background: rgb(0 0 0 / 0.42);
    backdrop-filter: blur(2px);
    display: flex;
    justify-content: flex-end;
    animation: fadeIn var(--t-fast) ease;
  }
  .drawer {
    width: min(440px, 100%);
    height: 100%;
    background: var(--surface-elevated);
    border-left: 1px solid var(--border);
    box-shadow: var(--shadow-lg);
    padding: 22px;
    display: flex;
    flex-direction: column;
    gap: 16px;
    overflow-y: auto;
    animation: slideIn var(--t-med) cubic-bezier(.2,.9,.3,1);
  }
  .drawer-head {
    display: flex;
    justify-content: space-between;
    align-items: flex-start;
    gap: 12px;
  }
  .app-heading {
    min-width: 0;
    display: flex;
    align-items: center;
    gap: 12px;
  }
  .app-heading-text { min-width: 0; }
  .drawer-head h2 {
    margin: 4px 0 2px;
    font-size: 20px;
  }
  .drawer-head p {
    margin: 0;
  }
  .cat-pill {
    display: inline-block;
    font-size: 11px;
    font-weight: 600;
    padding: 2px 8px;
    border-radius: 999px;
    background: var(--surface-2);
    border: 1px solid var(--border);
    color: var(--text-2);
  }
  .desc {
    margin: 0;
    font-size: 14px;
    line-height: 1.55;
    color: var(--text-2);
  }
  .facts {
    margin: 0;
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 10px 14px;
    padding: 12px;
    border-radius: var(--r-md);
    background: var(--surface);
    border: 1px solid var(--border);
  }
  .facts .full {
    grid-column: 1 / -1;
  }
  .facts dt {
    font-size: 11px;
    text-transform: uppercase;
    letter-spacing: 0.04em;
    color: var(--muted);
    margin-bottom: 2px;
  }
  .facts dd {
    margin: 0;
    font-size: 13px;
    color: var(--text);
    word-break: break-word;
  }
  .ext-link {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    color: var(--accent);
    text-decoration: none;
    border: 0;
    padding: 0;
    background: transparent;
    font: inherit;
    cursor: pointer;
  }
  .ext-link:hover {
    text-decoration: underline;
  }
  .sources-heading {
    display: flex;
    align-items: center;
    justify-content: space-between;
    flex-wrap: wrap;
    gap: 8px;
    margin-bottom: 8px;
  }
  .sources-sec h3 {
    margin: 0;
    font-size: 13px;
    color: var(--text-2);
    font-weight: 600;
  }
  .source-list {
    list-style: none;
    margin: 0;
    padding: 0;
    display: grid;
    gap: 8px;
  }
  .source-row {
    padding: 10px 12px;
    border-radius: var(--r-md);
    background: var(--surface);
    border: 1px solid var(--border);
    display: grid;
    gap: 4px;
  }
  .source-row.best {
    border-color: var(--accent);
    background: color-mix(in srgb, var(--accent) 8%, var(--surface));
  }
  .source-top {
    display: flex;
    align-items: center;
    gap: 6px;
    flex-wrap: wrap;
  }
  .source-name {
    font-weight: 600;
    font-size: 13px;
  }
  .os-tag {
    font-size: 11px;
    color: var(--muted);
    background: var(--surface-2);
    padding: 1px 7px;
    border-radius: 999px;
  }
  .best-badge {
    margin-left: auto;
    font-size: 11px;
    font-weight: 600;
    color: #fff;
    background: var(--accent);
    padding: 2px 8px;
    border-radius: 999px;
  }
  .source-val {
    font-family: var(--mono);
    font-size: 12px;
    color: var(--text-2);
    word-break: break-all;
  }
  .drawer-foot {
    margin-top: auto;
    padding-top: 12px;
    border-top: 1px solid var(--border);
    display: flex;
    justify-content: flex-end;
    gap: 8px;
  }
  .selected-btn {
    border-color: var(--accent);
    color: var(--accent);
  }
  @keyframes fadeIn { from { opacity: 0; } }
  @keyframes slideIn { from { transform: translateX(24px); opacity: 0; } }
</style>
