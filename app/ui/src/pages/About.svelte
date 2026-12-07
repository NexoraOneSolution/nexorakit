<script lang="ts">
  import Icon from '../components/Icon.svelte';
  import CompanyCard from '../components/CompanyCard.svelte';
  import { getBuildStatus, openExternal, type BuildStatus } from '../lib/tauri';
  import { LEGAL } from '../lib/company';

  let { version, osLabel }: { version: string; osLabel: string } = $props();

  const site = 'https://nexorakit.nexoraonesolution.com';
  let build = $state<BuildStatus | null>(null);
  let buildError = $state('');
  $effect(() => {
    getBuildStatus().then((b) => (build = b)).catch((e) => (buildError = String(e)));
  });

  // Plain-language summary of the official-build check.
  const verdict = $derived.by(() => {
    if (!build) return null;
    if (build.devBuild) return { tone: 'warn', title: 'Development build', text: 'Built from source for testing; official-build checks are skipped.' };
    if (!build.engine.ok)
      return { tone: 'bad', title: 'Modified copy', text: `Some app files were changed after installation (${build.engine.problems.slice(0, 2).join(', ')}). Tasks are blocked. Reinstall from the official website.` };
    const sig = build.signature;
    if (sig && sig.status === 'HashMismatch')
      return { tone: 'bad', title: 'Modified copy', text: 'The app file does not match its signature. Reinstall from the official website.' };
    if (sig && sig.status === 'Valid')
      return { tone: 'ok', title: 'Official build', text: `Signed by ${sig.signer || 'a trusted publisher'}; all ${build.engine.checked} engine files verified.` };
    return { tone: 'ok', title: 'Official files', text: `All ${build.engine.checked} engine files match this release.${sig ? ' This installer is not code-signed yet.' : ''}` };
  });

  const contact = $derived(`${site}/contact?type=support-bug&version=${encodeURIComponent(version)}&os=${encodeURIComponent(osLabel)}`);
</script>

<div class="page">
  <section class="about">
    <img src="/logo.png" alt="" width="72" height="72" />
    <h1>NexoraOne Kit</h1>
    <p class="muted">Version {version} · Free all-in-one PC setup toolkit</p>
    {#if verdict}
      <div class="verdict {verdict.tone}" role="status">
        <Icon name="shield" size={16} />
        <span><strong>{verdict.title}.</strong> {verdict.text}</span>
      </div>
    {:else if buildError}
      <p class="muted small">Could not check the build: {buildError}</p>
    {/if}
    <p class="muted small">By NexoraOne Solution · MIT licence · Apps are installed from their official sources under their own licences.</p>
    <div class="links">
      <button class="btn" onclick={() => openExternal(contact)}><Icon name="message" size={16} /> Contact / report a problem</button>
      <button class="btn ghost" onclick={() => openExternal(site)}><Icon name="globe" size={16} /> Website</button>
      <button class="btn ghost" onclick={() => openExternal('https://github.com/NexoraOneSolution/nexorakit')}><Icon name="code" size={16} /> Source code</button>
      <button class="btn ghost" onclick={() => openExternal(LEGAL.privacy)}><Icon name="shield" size={16} /> Privacy policy</button>
      <button class="btn ghost" onclick={() => openExternal(LEGAL.terms)}><Icon name="file" size={16} /> Terms of use</button>
    </div>
    <p class="muted small legal">NexoraOne Kit has no ads, analytics, tracking or accounts. What it finds on this PC stays on this PC.
      Using it means you accept the <button class="link small" onclick={() => openExternal(LEGAL.terms)}>Terms of use</button> and the
      <button class="link small" onclick={() => openExternal(LEGAL.privacy)}>Privacy policy</button>. © 2026 NexoraOne Solution.</p>
    <p class="muted small kbd">Tip: press <kbd>Ctrl</kbd> + <kbd>K</kbd> anywhere to search pages, actions and apps.</p>
  </section>
  <CompanyCard />
</div>

<style>
  .about { display: grid; justify-items: center; text-align: center; gap: 6px; padding: 40px 0; }
  .about img { border-radius: 18px; margin-bottom: 8px; }
  h1 { margin: 0; font-size: 26px; }
  p { margin: 0; }
  .legal { max-width: 620px; line-height: 1.5; margin-bottom: 8px; }
  .links { display: flex; flex-wrap: wrap; justify-content: center; gap: 8px; margin: 18px 0; }
  .verdict { display: flex; align-items: flex-start; gap: 8px; max-width: 560px; margin: 10px 0 4px; padding: 10px 14px; border-radius: 10px; border: 1px solid var(--border); text-align: left; font-size: 13px; }
  .verdict.ok { border-color: color-mix(in srgb, #22c55e 45%, transparent); background: color-mix(in srgb, #22c55e 10%, transparent); }
  .verdict.warn { border-color: color-mix(in srgb, #f59e0b 45%, transparent); background: color-mix(in srgb, #f59e0b 10%, transparent); }
  .verdict.bad { border-color: color-mix(in srgb, #ef4444 55%, transparent); background: color-mix(in srgb, #ef4444 12%, transparent); }
  kbd { font-family: var(--mono); font-size: 11px; padding: 1px 6px; border: 1px solid var(--border); border-bottom-width: 2px; border-radius: 4px; }
</style>
