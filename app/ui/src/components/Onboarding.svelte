<script lang="ts">
  import Icon, { PRESET_ICONS } from './Icon.svelte';
  import AppPicker from './AppPicker.svelte';
  import { catalog } from '../lib/catalog.svelte';
  import { settings } from '../lib/settings.svelte';
  import { openExternal } from '../lib/tauri';
  import { LEGAL } from '../lib/company';

  let { open = $bindable(false), osLabel, onInstall }: { open?: boolean; osLabel: string; onInstall: (ids: string[]) => void } = $props();

  let step = $state(0);
  let profiles = $state<string[]>([]);
  let selected = $state<string[]>([]);

  const steps = ['Welcome', 'Your PC', 'Pick apps', 'Ready'];

  $effect(() => {
    if (open) { step = 0; profiles = []; selected = [...settings.selection]; }
  });

  function toggleProfile(id: string) {
    profiles = profiles.includes(id) ? profiles.filter((p) => p !== id) : [...profiles, id];
  }

  function next() {
    if (step === 1) {
      // Pre-select everything from the chosen profiles; the user fine-tunes it next.
      const ids = new Set(selected);
      for (const p of catalog.presets) if (profiles.includes(p.id)) p.apps.forEach((a) => ids.add(a));
      selected = [...ids];
    }
    step = Math.min(step + 1, steps.length - 1);
  }

  function finish(install: boolean) {
    settings.onboarded = true;
    settings.selection = selected;
    open = false;
    if (install && selected.length) onInstall(selected);
  }

  function onKey(e: KeyboardEvent) {
    if (e.key === 'Escape') finish(false);
  }

  const selectedApps = $derived(selected.map((id) => catalog.byId(id)).filter((a) => !!a));
</script>

<svelte:window onkeydown={open ? onKey : undefined} />

{#if open}
  <div class="overlay" role="dialog" aria-modal="true" aria-labelledby="ob-title">
    <div class="wizard" class:wide={step === 2}>
      <nav class="steps" aria-label="Setup progress">
        {#each steps as s, i (s)}
          <span class="dot" class:done={i < step} class:cur={i === step}>{#if i < step}<Icon name="check" size={12} stroke={3} />{:else}{i + 1}{/if}</span>
          <span class="sl" class:cur={i === step}>{s}</span>
          {#if i < steps.length - 1}<span class="line" class:done={i < step}></span>{/if}
        {/each}
        <button class="link small skip" onclick={() => finish(false)}>Skip setup</button>
      </nav>

      <div class="content">
        {#if step === 0}
          <div class="hero">
            <img src="/logo.png" alt="" width="72" height="72" />
            <h1 id="ob-title">Let’s set up your PC</h1>
            <p class="muted">Pick what you need and NexoraOne Kit installs it in one go: silently, from each app’s official source, with nothing extra bundled.</p>
            <div class="facts">
              <span><Icon name="monitor" size={16} /> {osLabel}</span>
              <span><Icon name="shield" size={16} /> Official sources only</span>
              <span><Icon name="package" size={16} /> {catalog.apps.length} free apps</span>
            </div>
            <p class="muted small consent">By continuing you accept the <button class="link small" onclick={() => openExternal(LEGAL.terms)}>Terms of use</button>
              and the <button class="link small" onclick={() => openExternal(LEGAL.privacy)}>Privacy policy</button>. No ads, no tracking, no account.</p>
          </div>
        {:else if step === 1}
          <h2 id="ob-title">What do you use this PC for?</h2>
          <p class="muted">Choose one or more. We’ll pre-select apps you can change on the next step.</p>
          <div class="profiles">
            {#each catalog.presets as p (p.id)}
              {@const on = profiles.includes(p.id)}
              <button class="profile" class:on role="checkbox" aria-checked={on} onclick={() => toggleProfile(p.id)}>
                <span class="pi"><Icon name={PRESET_ICONS[p.id] ?? 'package'} size={22} /></span>
                <span class="pn">{p.name}</span>
                <span class="pd muted small">{p.description}</span>
                <span class="pc muted small">{p.apps.length} apps</span>
              </button>
            {/each}
          </div>
        {:else if step === 2}
          <h2 id="ob-title">Choose your apps</h2>
          <p class="muted">{selected.length ? `${selected.length} selected. Add or remove anything.` : 'Select the apps you want.'}</p>
          <div class="pickwrap"><AppPicker bind:selected compact /></div>
        {:else}
          <h2 id="ob-title">{selected.length ? `Ready to install ${selected.length} apps` : 'You’re all set'}</h2>
          {#if selected.length}
            <p class="muted">Installs run in the background. You can keep using NexoraOne Kit and cancel at any time.</p>
            <div class="summary">
              {#each selectedApps as a (a!.id)}<span class="pill">{a!.name}</span>{/each}
            </div>
          {:else}
            <p class="muted">You didn’t pick any apps. You can install apps any time from <b>Install apps</b>.</p>
          {/if}
        {/if}
      </div>

      <footer>
        {#if step > 0}<button class="btn ghost" onclick={() => (step -= 1)}>Back</button>{:else}<span></span>{/if}
        {#if step < steps.length - 1}
          <button class="btn primary" onclick={next}>
            {step === 0 ? 'Get started' : 'Continue'} <Icon name="arrowRight" size={16} />
          </button>
        {:else}
          <button class="btn primary" onclick={() => finish(true)}>
            {selected.length ? `Install ${selected.length} apps` : 'Finish'} <Icon name={selected.length ? 'download' : 'check'} size={16} />
          </button>
        {/if}
      </footer>
    </div>
  </div>
{/if}

<style>
  .consent { margin-top: 14px; }
  .overlay { position: fixed; inset: 0; z-index: 120; display: grid; place-items: center; background: color-mix(in srgb, var(--bg) 70%, transparent); backdrop-filter: blur(8px); animation: fade var(--t-med) ease; padding: 24px; }
  .wizard { width: min(760px, 100%); max-height: 100%; display: flex; flex-direction: column; background: var(--surface-elevated); border: 1px solid var(--border); border-radius: var(--r-xl); box-shadow: var(--shadow-lg); overflow: hidden; animation: pop var(--t-slow) cubic-bezier(.2,.9,.3,1); transition: width var(--t-slow) ease; }
  .wizard.wide { width: min(1080px, 100%); height: 100%; }
  .steps { display: flex; align-items: center; gap: 8px; padding: 16px 24px; border-bottom: 1px solid var(--border); font-size: 12px; }
  .dot { width: 22px; height: 22px; border-radius: 50%; display: grid; place-items: center; font-size: 11px; font-weight: 700; border: 1.5px solid var(--border-strong); color: var(--muted); transition: all var(--t-med); }
  .dot.cur { border-color: var(--accent); color: var(--accent); }
  .dot.done { background: var(--accent); border-color: var(--accent); color: #fff; }
  .sl { color: var(--muted); }
  .sl.cur { color: var(--text); font-weight: 600; }
  .line { width: 28px; height: 2px; border-radius: 2px; background: var(--border); }
  .line.done { background: var(--accent); }
  .skip { margin-left: auto; }
  .content { padding: 28px 32px; overflow: auto; flex: 1; min-height: 0; display: flex; flex-direction: column; }
  .content h2 { margin: 0 0 4px; font-size: 22px; }
  .content > p { margin: 0 0 18px; }
  .hero { display: grid; justify-items: center; text-align: center; gap: 10px; padding: 18px 0 8px; }
  .hero img { border-radius: 18px; box-shadow: 0 10px 30px color-mix(in srgb, var(--accent) 35%, transparent); }
  .hero h1 { margin: 8px 0 0; font-size: 28px; letter-spacing: -0.02em; }
  .hero p { max-width: 520px; margin: 0; line-height: 1.55; }
  .facts { display: flex; flex-wrap: wrap; justify-content: center; gap: 8px; margin-top: 10px; }
  .facts span { display: inline-flex; align-items: center; gap: 6px; padding: 6px 12px; border-radius: 999px; background: var(--surface-2); font-size: 13px; color: var(--text-2); }
  .profiles { display: grid; grid-template-columns: repeat(auto-fill, minmax(210px, 1fr)); gap: 10px; }
  .profile { display: grid; grid-template-columns: 44px 1fr; grid-template-rows: auto auto auto; column-gap: 12px; text-align: left; padding: 14px; border-radius: var(--r-lg); border: 1.5px solid var(--border); background: var(--surface); color: var(--text); font: inherit; cursor: pointer; transition: border-color var(--t-fast), background var(--t-fast), transform var(--t-fast); }
  .profile:hover { border-color: var(--border-strong); }
  .profile:active { transform: scale(0.985); }
  .profile.on { border-color: var(--accent); background: color-mix(in srgb, var(--accent) 9%, var(--surface)); }
  .pi { grid-row: 1 / 4; width: 44px; height: 44px; border-radius: 12px; display: grid; place-items: center; background: var(--surface-2); color: var(--accent); }
  .on .pi { background: var(--accent); color: #fff; }
  .pn { font-weight: 600; }
  .pd { line-height: 1.4; }
  .pc { margin-top: 4px; }
  .pickwrap { flex: 1; min-height: 0; overflow: auto; padding-right: 4px; }
  .summary { display: flex; flex-wrap: wrap; gap: 6px; }
  .pill { padding: 5px 10px; border-radius: 999px; background: var(--surface-2); font-size: 13px; }
  footer { display: flex; justify-content: space-between; padding: 14px 24px; border-top: 1px solid var(--border); background: var(--surface); }
  @keyframes fade { from { opacity: 0; } }
  @keyframes pop { from { transform: translateY(10px) scale(0.98); opacity: 0; } }
</style>
