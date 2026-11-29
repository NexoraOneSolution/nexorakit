<script lang="ts">
  import Icon from './Icon.svelte';
  import type { Snippet } from 'svelte';

  let {
    open = $bindable(false),
    title,
    confirmLabel = 'Continue',
    danger = false,
    typeToConfirm = '',
    onConfirm,
    children
  }: {
    open?: boolean;
    title: string;
    confirmLabel?: string;
    danger?: boolean;
    /** When set, the user must type this exact text before confirming. */
    typeToConfirm?: string;
    onConfirm: () => void;
    children?: Snippet;
  } = $props();

  let typed = $state('');
  let dialogEl = $state<HTMLDivElement>();
  $effect(() => { if (open) { typed = ''; queueMicrotask(() => dialogEl?.querySelector<HTMLElement>('input, .btn.cancel')?.focus()); } });

  const canConfirm = $derived(!typeToConfirm || typed.trim() === typeToConfirm);

  function confirm() {
    if (!canConfirm) return;
    open = false;
    onConfirm();
  }
</script>

{#if open}
  <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
  <div class="scrim" onclick={() => (open = false)}>
    <div class="dlg" bind:this={dialogEl} role="alertdialog" aria-modal="true" aria-labelledby="cd-title" tabindex="-1"
      onclick={(e) => e.stopPropagation()} onkeydown={(e) => { if (e.key === 'Escape') open = false; }}>
      <div class="head">
        <span class="ic" class:danger><Icon name={danger ? 'alert' : 'info'} size={20} stroke={2.2} /></span>
        <h2 id="cd-title">{title}</h2>
      </div>
      <div class="body">{@render children?.()}</div>
      {#if typeToConfirm}
        <label class="type">
          Type <b>{typeToConfirm}</b> to confirm
          <input bind:value={typed} autocomplete="off" spellcheck="false" onkeydown={(e) => e.key === 'Enter' && confirm()} />
        </label>
      {/if}
      <div class="foot">
        <button class="btn cancel" onclick={() => (open = false)}>Cancel</button>
        <button class="btn {danger ? 'danger' : 'primary'}" disabled={!canConfirm} onclick={confirm}>{confirmLabel}</button>
      </div>
    </div>
  </div>
{/if}

<style>
  .scrim { position: fixed; inset: 0; z-index: 160; display: grid; place-items: center; padding: 24px; background: rgb(0 0 0 / 0.4); backdrop-filter: blur(3px); animation: fade var(--t-fast) ease; }
  .dlg { width: min(480px, 100%); background: var(--surface-elevated); border: 1px solid var(--border); border-radius: var(--r-xl); box-shadow: var(--shadow-lg); padding: 22px; display: grid; gap: 14px; animation: pop var(--t-med) cubic-bezier(.2,.9,.3,1.1); }
  .head { display: flex; align-items: center; gap: 12px; }
  .head h2 { margin: 0; font-size: 18px; }
  .ic { width: 38px; height: 38px; border-radius: 50%; display: grid; place-items: center; background: color-mix(in srgb, var(--accent) 15%, transparent); color: var(--accent); flex: none; }
  .ic.danger { background: color-mix(in srgb, var(--danger) 15%, transparent); color: var(--danger); }
  .body { color: var(--text-2); line-height: 1.55; font-size: 14px; }
  .body :global(p) { margin: 0 0 8px; }
  .body :global(ul) { margin: 0 0 8px; padding-left: 18px; }
  .type { display: grid; gap: 6px; font-size: 13px; color: var(--text-2); }
  .type input { height: 38px; padding: 0 12px; border-radius: var(--r-md); border: 1px solid var(--border-strong); background: var(--surface); color: var(--text); font: inherit; font-family: var(--mono); }
  .type input:focus { outline: none; border-color: var(--danger); box-shadow: 0 0 0 3px color-mix(in srgb, var(--danger) 25%, transparent); }
  .foot { display: flex; justify-content: flex-end; gap: 8px; }
  :global(.btn.danger) { border-color: transparent; color: #fff; background: var(--danger); }
  :global(.btn.danger:hover:not(:disabled)) { filter: brightness(1.08); background: var(--danger); }
  @keyframes fade { from { opacity: 0; } }
  @keyframes pop { from { transform: translateY(8px) scale(0.98); opacity: 0; } }
</style>
