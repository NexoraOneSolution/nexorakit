<script lang="ts">
  import Icon from '../components/Icon.svelte';
  import ConfirmDialog from '../components/ConfirmDialog.svelte';
  import { engine } from '../lib/engine.svelte';
  import { useQuery } from '../lib/loader.svelte';

  interface Lic { Product?: string; Status?: string; PartialKey?: string; Details?: string; Installed?: boolean }
  const status = useQuery<{ windows: Lic | null; office: Lic | Lic[] | null }>('license.status');
  $effect(() => { engine.finishedCount; status.load(); });

  let key = $state('');
  let confirm = $state(false);

  // Formats as XXXXX-XXXXX-XXXXX-XXXXX-XXXXX while typing.
  function onKeyInput(e: Event) {
    const raw = (e.target as HTMLInputElement).value.toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 25);
    key = raw.match(/.{1,5}/g)?.join('-') ?? '';
  }
  const keyOk = $derived(/^[A-Z0-9]{5}(-[A-Z0-9]{5}){4}$/.test(key));
  const winActive = $derived(/licensed|activated/i.test(status.data?.windows?.Status ?? ''));
  const office = $derived(Array.isArray(status.data?.office) ? status.data?.office[0] : status.data?.office);
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>Licensing</h1>
      <p class="muted">Check activation and use your own genuine product key. NexoraOne Kit never includes or downloads activation tools.</p>
    </div>
  </header>

  <div class="cols">
    <section class="card lic">
      <span class="big" class:ok={winActive}><Icon name={winActive ? 'check' : 'alert'} size={22} stroke={2.4} /></span>
      <div>
        <h3>Windows</h3>
        {#if status.data?.windows}
          <p><b>{status.data.windows.Status}</b></p>
          <p class="muted small">{status.data.windows.Product}{#if status.data.windows.PartialKey}{' · '}key ends in {status.data.windows.PartialKey}{/if}</p>
        {:else if status.error}<p class="bad small">{status.error}</p>
        {:else}<p class="muted small">Checking…</p>{/if}
      </div>
    </section>
    <section class="card lic">
      <span class="big" class:ok={!!office && /licensed/i.test(office.Status ?? '')}><Icon name="briefcase" size={22} /></span>
      <div>
        <h3>Microsoft Office</h3>
        {#if office && office.Installed !== false && office.Status}
          <p><b>{office.Status}</b></p><p class="muted small">{office.Product ?? office.Details}</p>
        {:else if office && office.Installed === false}
          <p class="muted small">Office is not installed on this PC.</p>
        {:else if status.loading}<p class="muted small">Checking…</p>
        {:else}<p class="muted small">No Office volume licence found on this PC.</p>{/if}
      </div>
    </section>
  </div>

  <section class="card">
    <h3><Icon name="lock" size={16} /> Enter your product key</h3>
    <p class="muted small hint">For a genuine Windows key you bought (for example from the Microsoft Store or a sticker on your PC).</p>
    <div class="inline">
      <input value={key} oninput={onKeyInput} placeholder="XXXXX-XXXXX-XXXXX-XXXXX-XXXXX" maxlength="29" spellcheck="false" autocomplete="off" aria-label="Product key" />
      <button class="btn primary" disabled={!keyOk || engine.running} onclick={() => (confirm = true)}>Install key</button>
    </div>
  </section>

  <div class="links">
    <button class="btn ghost" disabled={engine.running} onclick={() => engine.startTool('license.openActivation', {}, 'Opening activation settings')}><Icon name="settings" size={15} /> Activation settings</button>
    <button class="btn ghost" disabled={engine.running} onclick={() => engine.startTool('license.buy', {}, 'Opening Microsoft Store')}><Icon name="external" size={15} /> Buy Windows from Microsoft</button>
  </div>
</div>

<ConfirmDialog bind:open={confirm} title="Install this product key?" confirmLabel="Install key" onConfirm={() => { engine.startTool('license.setKey', { key }, 'Installing product key'); key = ''; }}>
  <p>Windows will switch to the key <code>{key}</code> and try to activate. Only use a key you own.</p>
</ConfirmDialog>

<style>
  .cols { display: grid; grid-template-columns: repeat(auto-fit, minmax(300px, 1fr)); gap: 10px; margin-bottom: 10px; }
  .cols .card { margin: 0; }
  .lic { display: flex; gap: 14px; align-items: flex-start; }
  .big { width: 44px; height: 44px; border-radius: 12px; display: grid; place-items: center; background: color-mix(in srgb, var(--warning) 16%, transparent); color: var(--warning); flex: none; }
  .big.ok { background: color-mix(in srgb, var(--success) 16%, transparent); color: var(--success); }
  h3 { display: flex; align-items: center; gap: 8px; margin: 0 0 4px; font-size: 15px; }
  p { margin: 0; }
  .hint { margin: 0 0 10px; }
  .bad { color: var(--danger); }
  .inline { display: flex; gap: 8px; max-width: 560px; }
  input { flex: 1; height: 38px; padding: 0 12px; border-radius: var(--r-md); border: 1px solid var(--border-strong); background: var(--surface); color: var(--text); font-family: var(--mono); font-size: 14px; letter-spacing: 0.04em; }
  input:focus { outline: none; border-color: var(--accent); box-shadow: 0 0 0 3px var(--ring); }
  .links { display: flex; gap: 8px; flex-wrap: wrap; }
  code { font-family: var(--mono); }
</style>
