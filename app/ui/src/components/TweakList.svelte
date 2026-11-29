<script lang="ts">
  import type { TweakItem } from '../lib/types';

  /** `desired` maps tweak id -> wanted on/off state; only changed entries are pending. */
  let { items, desired = $bindable<Record<string, boolean>>({}) }: { items: TweakItem[]; desired?: Record<string, boolean> } = $props();

  function value(t: TweakItem) {
    return t.id in desired ? desired[t.id] : t.applied;
  }

  function toggle(t: TweakItem) {
    const next = !value(t);
    const copy = { ...desired };
    if (next === t.applied) delete copy[t.id];
    else copy[t.id] = next;
    desired = copy;
  }
</script>

<ul class="tweaks">
  {#each items as t (t.id)}
    {@const on = value(t)}
    {@const pending = t.id in desired}
    <li class:pending>
      <div class="txt">
        <span class="nm">{t.name}{#if t.applied && !pending}<span class="tag">On</span>{/if}{#if pending}<span class="tag pend">{on ? 'Will turn on' : 'Will undo'}</span>{/if}</span>
        {#if t.description}<span class="ds muted small">{t.description}</span>{/if}
      </div>
      <label class="switch" aria-label={t.name}>
        <input type="checkbox" checked={on} onchange={() => toggle(t)} />
        <span class="track"><span class="thumb"></span></span>
      </label>
    </li>
  {/each}
</ul>

<style>
  .tweaks { list-style: none; margin: 0; padding: 0; display: grid; }
  li { display: flex; align-items: center; gap: 16px; padding: 12px 4px; border-bottom: 1px solid var(--border); transition: background var(--t-fast); }
  li:last-child { border-bottom: 0; }
  li.pending { background: color-mix(in srgb, var(--accent) 6%, transparent); border-radius: var(--r-sm); }
  .txt { flex: 1; display: grid; gap: 2px; min-width: 0; }
  .nm { font-weight: 600; display: flex; align-items: center; gap: 8px; }
  .tag { font-size: 10px; font-weight: 700; text-transform: uppercase; letter-spacing: 0.04em; padding: 2px 6px; border-radius: 4px; background: color-mix(in srgb, var(--success) 18%, transparent); color: var(--success); }
  .tag.pend { background: color-mix(in srgb, var(--accent) 18%, transparent); color: var(--accent); }
  .ds { line-height: 1.4; }
</style>
