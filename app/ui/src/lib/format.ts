/** "1.1.0" -> "v1.1.0"; non-numeric labels such as "preview" are shown as-is. */
export function fmtVersion(v: string): string {
  return /^\d/.test(v) ? `v${v}` : v;
}
