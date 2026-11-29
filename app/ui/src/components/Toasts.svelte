<script lang="ts">
  import Icon from './Icon.svelte';
  import { toasts } from '../lib/toasts.svelte';
  const icons = { info: 'info', success: 'check', warning: 'alert', error: 'alert' } as const;
</script>

<div class="toasts" role="region" aria-live="polite" aria-label="Notifications">
  {#each toasts.items as t (t.id)}
    <div class="toast {t.kind}" role={t.kind === 'error' ? 'alert' : 'status'}>
      <span class="ic"><Icon name={icons[t.kind]} size={16} stroke={2.2} /></span>
      <div class="txt">
        <strong>{t.title}</strong>
        {#if t.body}<span>{t.body}</span>{/if}
      </div>
      <button class="icon-btn" onclick={() => toasts.dismiss(t.id)} aria-label="Dismiss"><Icon name="x" size={14} /></button>
    </div>
  {/each}
</div>

<style>
  .toasts { position: fixed; right: 16px; bottom: 16px; display: grid; gap: 8px; z-index: 200; width: min(380px, calc(100vw - 32px)); }
  .toast {
    display: grid; grid-template-columns: 24px 1fr auto; gap: 10px; align-items: start; padding: 12px; border-radius: var(--r-md);
    background: var(--surface-elevated); border: 1px solid var(--border); box-shadow: var(--shadow-lg);
    animation: pop var(--t-med) cubic-bezier(.2,.9,.3,1.2);
  }
  .ic { width: 24px; height: 24px; border-radius: 50%; display: grid; place-items: center; color: #fff; background: var(--accent); }
  .success .ic { background: var(--success); }
  .warning .ic { background: var(--warning); }
  .error .ic { background: var(--danger); }
  .txt { display: grid; gap: 2px; font-size: 13px; }
  .txt span { color: var(--muted); }
  @keyframes pop { from { transform: translateY(8px) scale(0.98); opacity: 0; } }
</style>
