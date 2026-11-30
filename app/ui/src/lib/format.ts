/** "1.1.0" -> "v1.1.0"; non-numeric labels such as "preview" are shown as-is. */
export function fmtVersion(v: string): string {
  return /^\d/.test(v) ? `v${v}` : v;
}

/** 1536 -> "1.5 KB" (binary units, one decimal under 100). */
export function fmtBytes(n: number | null | undefined): string {
  if (!n || n < 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  let i = 0;
  let v = n;
  while (v >= 1024 && i < units.length - 1) { v /= 1024; i++; }
  return `${v >= 100 || i === 0 ? Math.round(v) : v.toFixed(1)} ${units[i]}`;
}

export function fmtRate(bytesPerSec: number): string {
  return `${fmtBytes(bytesPerSec)}/s`;
}

/** 93784 -> "1d 2h", 3700 -> "1h 1m", 75 -> "1m". */
export function fmtDuration(secs: number | null | undefined): string {
  if (secs == null || secs < 0) return '—';
  const d = Math.floor(secs / 86400);
  const h = Math.floor((secs % 86400) / 3600);
  const m = Math.floor((secs % 3600) / 60);
  if (d) return `${d}d ${h}h`;
  if (h) return `${h}h ${m}m`;
  return `${Math.max(m, secs > 0 ? 1 : 0)}m`;
}

export function pct(used: number, total: number): number {
  return total > 0 ? Math.round((used / total) * 100) : 0;
}
