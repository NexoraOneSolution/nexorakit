<script lang="ts">
  /** Tiny area chart for live history. `max` = fixed scale (e.g. 100 for %); otherwise auto. */
  let { values, max = 0, height = 40, color = 'var(--accent)' }: { values: number[]; max?: number; height?: number; color?: string } = $props();

  const W = 120;
  const pts = $derived.by(() => {
    if (values.length < 2) return '';
    const top = max || Math.max(1, ...values) * 1.15;
    const step = W / (values.length - 1);
    return values.map((v, i) => `${(i * step).toFixed(1)},${(height - (Math.min(v, top) / top) * (height - 2) - 1).toFixed(1)}`).join(' ');
  });
</script>

<svg viewBox="0 0 {W} {height}" preserveAspectRatio="none" class="spark" style="--c:{color}" aria-hidden="true">
  {#if pts}
    <polygon points="0,{height} {pts} {W},{height}" class="fill" />
    <polyline points={pts} class="line" />
  {/if}
</svg>

<style>
  .spark { width: 100%; height: 100%; display: block; overflow: visible; }
  .line { fill: none; stroke: var(--c); stroke-width: 1.6; vector-effect: non-scaling-stroke; stroke-linejoin: round; }
  .fill { fill: color-mix(in srgb, var(--c) 16%, transparent); }
</style>
