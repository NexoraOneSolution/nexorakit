<script lang="ts">
  import Icon from './Icon.svelte';
  import { engine } from '../lib/engine.svelte';
  import { revealPath } from '../lib/tools';

  let showLog = $state(false);
  let logEl = $state<HTMLDivElement>();

  $effect(() => {
    // Keep the log scrolled to the newest line.
    engine.log.length;
    if (showLog && logEl) logEl.scrollTop = logEl.scrollHeight;
  });

  const c = $derived(engine.counts);
  const stateIcon: Record<string, string> = { done: 'check', skipped: 'minus', failed: 'x', queued: 'chevronRight', working: 'refresh' };
</script>

{#if engine.label}
  <section class="panel" class:open={engine.panelOpen} aria-label="Current task">
    <header>
      <button class="title" onclick={() => (engine.panelOpen = !engine.panelOpen)} aria-expanded={engine.panelOpen}>
        {#if engine.running}<span class="spinner" aria-hidden="true"></span>
        {:else if engine.result === 'ok'}<span class="badge ok"><Icon name="check" size={13} stroke={2.6} /></span>
        {:else}<span class="badge warn"><Icon name="alert" size={13} stroke={2.4} /></span>{/if}
        <span class="label">{engine.label}</span>
        <span class="muted small">
          {#if engine.running}{engine.progress}%{:else if engine.result === 'cancelled'}Cancelled{:else if engine.result === 'ok'}Done{:else}Finished with problems{/if}
          {#if c.total} · {c.done} done{#if c.skipped}, {c.skipped} skipped{/if}{#if c.failed}, <b class="bad">{c.failed} failed</b>{/if} of {c.total}{/if}
        </span>
        <Icon name={engine.panelOpen ? 'chevronDown' : 'chevronUp'} size={16} class="chev" />
      </button>
      {#if engine.running}
        <button class="btn danger-ghost sm" onclick={() => engine.cancel()}><Icon name="stop" size={14} /> Cancel</button>
      {:else}
        <button class="icon-btn" onclick={() => { engine.label = ''; }} aria-label="Dismiss"><Icon name="x" size={16} /></button>
      {/if}
    </header>
    <div class="bar" aria-hidden="true"><span style="width:{engine.progress}%" class:indeterminate={engine.running && engine.progress < 5}></span></div>

    {#if engine.panelOpen}
      <div class="body">
        {#if engine.queue.length}
          <ul class="queue">
            {#each engine.queue as q (q.id)}
              <li class={q.state}>
                <span class="st">{#if q.state === 'working'}<span class="spinner sm"></span>{:else}<Icon name={stateIcon[q.state]} size={14} stroke={2.4} />{/if}</span>
                <span class="qn">{q.name}</span>
                <span class="qm muted small" title={q.message}>{q.message}</span>
              </li>
            {/each}
          </ul>
        {/if}
        {#if engine.outputPath}
          <div class="out">
            <Icon name="file" size={14} /> <span class="small" title={engine.outputPath}>{engine.outputPath}</span>
            <button class="btn sm" onclick={() => revealPath(engine.outputPath!)}><Icon name="external" size={13} /> Show in folder</button>
          </div>
        {/if}
        <button class="link small" onclick={() => (showLog = !showLog)}>{showLog ? 'Hide' : 'Show'} details</button>
        {#if showLog}
          <div class="log" bind:this={logEl}>
            {#each engine.log as l, i (i)}<div class="ll {l.level}"><span class="t">{l.at}</span>{l.text}</div>{/each}
          </div>
        {/if}
      </div>
    {/if}
  </section>
{/if}

<style>
  .panel {
    border-top: 1px solid var(--border); background: var(--surface); box-shadow: 0 -8px 24px rgb(0 0 0 / 0.12);
    animation: rise var(--t-med) cubic-bezier(.2,.8,.2,1);
  }
  header { display: flex; align-items: center; gap: 8px; padding: 8px 12px 6px 8px; }
  .title { flex: 1; display: flex; align-items: center; gap: 10px; min-width: 0; padding: 4px 8px; border: 0; background: none; color: var(--text); font: inherit; cursor: pointer; border-radius: var(--r-sm); text-align: left; }
  .title:hover { background: var(--surface-2); }
  .label { font-weight: 600; white-space: nowrap; }
  .title :global(.chev) { margin-left: auto; color: var(--muted); }
  .bad { color: var(--danger); }
  .badge { width: 20px; height: 20px; border-radius: 50%; display: grid; place-items: center; color: #fff; flex: none; }
  .badge.ok { background: var(--success); }
  .badge.warn { background: var(--warning); }
  .bar { height: 3px; background: var(--surface-2); overflow: hidden; }
  .bar span { display: block; height: 100%; background: linear-gradient(90deg, var(--accent), var(--accent-2)); transition: width var(--t-med) ease; }
  .bar span.indeterminate { width: 30% !important; animation: indet 1.1s ease-in-out infinite; }
  .body { padding: 10px 16px 14px; max-height: 38vh; overflow: auto; display: grid; gap: 8px; }
  .queue { list-style: none; margin: 0; padding: 0; display: grid; grid-template-columns: repeat(auto-fill, minmax(260px, 1fr)); gap: 4px 16px; }
  .queue li { display: grid; grid-template-columns: 20px auto 1fr; align-items: center; gap: 8px; font-size: 13px; padding: 4px 0; }
  .st { display: grid; place-items: center; color: var(--muted); }
  .done .st { color: var(--success); }
  .failed .st { color: var(--danger); }
  .skipped .st { color: var(--muted); }
  .working .st { color: var(--accent); }
  .qn { font-weight: 500; white-space: nowrap; }
  .qm { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .failed .qm { color: var(--danger); }
  .out { display: flex; align-items: center; gap: 8px; padding: 8px 10px; border-radius: var(--r-sm); background: var(--surface-2); }
  .out span { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .log { font-family: var(--mono); font-size: 12px; background: var(--bg); border: 1px solid var(--border); border-radius: var(--r-sm); padding: 8px 10px; max-height: 180px; overflow: auto; }
  .ll { white-space: pre-wrap; word-break: break-word; line-height: 1.55; }
  .ll .t { color: var(--muted); margin-right: 8px; }
  .ll.ok { color: var(--success); }
  .ll.warn { color: var(--warning); }
  .ll.error { color: var(--danger); }
  @keyframes rise { from { transform: translateY(12px); opacity: 0; } }
  @keyframes indet { 0% { transform: translateX(-100%); } 100% { transform: translateX(400%); } }
</style>
