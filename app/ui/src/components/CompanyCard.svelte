<script lang="ts">
  import Icon from './Icon.svelte';
  import { openExternal } from '../lib/tauri';
  import { COMPANY, SERVICES } from '../lib/company';

  /** compact: one short row of services for the Home page; full: every service with its text. */
  let { compact = false }: { compact?: boolean } = $props();
</script>

<section class="card company" class:compact>
  <div class="head">
    <div>
      <span class="eyebrow">From the makers of NexoraOne Kit</span>
      <h3>{COMPANY.name}</h3>
      <p class="muted small">{COMPANY.tagline} IT services for offices, shops, schools and growing businesses. {COMPANY.city}.</p>
    </div>
    <div class="cta">
      <button class="btn primary" onclick={() => openExternal(COMPANY.services)}><Icon name="briefcase" size={15} /> Our services</button>
      <button class="btn" onclick={() => openExternal(COMPANY.whatsapp)}><Icon name="message" size={15} /> WhatsApp</button>
    </div>
  </div>
  <div class="grid">
    {#each compact ? SERVICES.slice(0, 4) : SERVICES as s (s.title)}
      <div class="svc">
        <Icon name={s.icon} size={18} />
        <div><b>{s.title}</b>{#if !compact}<span class="muted small">{s.text}</span>{/if}</div>
      </div>
    {/each}
  </div>
  <p class="muted small contact">
    <button class="link small" onclick={() => openExternal(`mailto:${COMPANY.email}`)}>{COMPANY.email}</button> · {COMPANY.phone}
    · <button class="link small" onclick={() => openExternal(COMPANY.site)}>nexoraonesolution.com</button>
    · <button class="link small" onclick={() => openExternal(COMPANY.products)}>Business software</button>
  </p>
</section>

<style>
  .company { border-color: color-mix(in srgb, var(--accent) 30%, var(--border)); background: linear-gradient(135deg, color-mix(in srgb, var(--accent) 7%, var(--surface)), var(--surface) 60%); }
  .head { display: flex; gap: 16px; align-items: flex-start; justify-content: space-between; flex-wrap: wrap; }
  .eyebrow { font-size: 11px; letter-spacing: .06em; text-transform: uppercase; color: var(--accent); font-weight: 600; }
  h3 { margin: 2px 0 4px; font-size: 17px; }
  .head p { margin: 0; max-width: 560px; line-height: 1.45; }
  .cta { display: flex; gap: 8px; flex-wrap: wrap; }
  .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(230px, 1fr)); gap: 8px; margin: 14px 0 10px; }
  .compact .grid { grid-template-columns: repeat(auto-fill, minmax(180px, 1fr)); }
  .svc { display: flex; gap: 10px; align-items: flex-start; padding: 10px 12px; border-radius: var(--r-md); border: 1px solid var(--border); background: var(--surface); }
  .svc :global(.icon) { color: var(--accent); flex: none; margin-top: 1px; }
  .svc div { display: grid; gap: 2px; font-size: 13px; }
  .contact { margin: 0; display: flex; flex-wrap: wrap; gap: 4px; align-items: center; }
</style>
