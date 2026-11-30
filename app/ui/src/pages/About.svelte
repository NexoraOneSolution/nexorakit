<script lang="ts">
  import Icon from '../components/Icon.svelte';
  import { openExternal } from '../lib/tauri';

  let { version, osLabel }: { version: string; osLabel: string } = $props();

  const site = 'https://nexorakit.nexoraonesolution.com';
  const contact = $derived(`${site}/contact?type=support-bug&version=${encodeURIComponent(version)}&os=${encodeURIComponent(osLabel)}`);
</script>

<div class="page">
  <section class="about">
    <img src="/logo.png" alt="" width="72" height="72" />
    <h1>NexoraOne Kit</h1>
    <p class="muted">Version {version} · Free all-in-one PC setup toolkit</p>
    <p class="muted small">By NexoraOne Solution · MIT licence · Apps are installed from their official sources under their own licences.</p>
    <div class="links">
      <button class="btn" onclick={() => openExternal(contact)}><Icon name="message" size={16} /> Contact / report a problem</button>
      <button class="btn ghost" onclick={() => openExternal(site)}><Icon name="globe" size={16} /> Website</button>
      <button class="btn ghost" onclick={() => openExternal('https://github.com/NexoraOneSolution/nexorakit')}><Icon name="code" size={16} /> Source code</button>
      <button class="btn ghost" onclick={() => openExternal(`${site}/privacy`)}><Icon name="shield" size={16} /> Privacy</button>
    </div>
    <p class="muted small kbd">Tip: press <kbd>Ctrl</kbd> + <kbd>K</kbd> anywhere to search pages, actions and apps.</p>
  </section>
</div>

<style>
  .about { display: grid; justify-items: center; text-align: center; gap: 6px; padding: 40px 0; }
  .about img { border-radius: 18px; margin-bottom: 8px; }
  h1 { margin: 0; font-size: 26px; }
  p { margin: 0; }
  .links { display: flex; flex-wrap: wrap; justify-content: center; gap: 8px; margin: 18px 0; }
  kbd { font-family: var(--mono); font-size: 11px; padding: 1px 6px; border: 1px solid var(--border); border-bottom-width: 2px; border-radius: 4px; }
</style>
