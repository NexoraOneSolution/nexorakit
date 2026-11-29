import { describe, it, expect } from 'vitest';
import { generateShareCode, sanitizePresetPayload, escapeCsvCell, sanitizeDisplayName, isValidEmail, constantTimeEqual, greetingName, runRetention } from './index';

describe('nexorakit-forms security helpers', () => {
  it('generates 8-char NXK-XXXXXXXX share codes', () => {
    expect(generateShareCode()).toMatch(/^NXK-[A-Z2-9]{8}$/);
  });

  it('sanitizes preset payloads and rejects invalid IDs', () => {
    const out = sanitizePresetPayload({ apps: ['7zip', 'bad;id', 'git'], tweaks: ['disable-bing-search'], email: 'secret@example.com' });
    expect(out).toEqual({ apps: ['7zip', 'git'], tweaks: ['disable-bing-search'] });
  });

  it('prevents CSV formula injection', () => {
    expect(escapeCsvCell('=HYPERLINK("http://evil")')).toBe('"\'=HYPERLINK(""http://evil"")"');
  });

  it('strips URLs and newlines from display names', () => {
    expect(sanitizeDisplayName("Alice https://evil.com\r\n")).toBe('Alice');
  });

  it('validates emails and constant-time comparison', () => {
    expect(isValidEmail('user@example.com')).toBe(true);
    expect(isValidEmail('bad-email')).toBe(false);
    expect(constantTimeEqual('abc', 'abc')).toBe(true);
    expect(constantTimeEqual('abc', 'abd')).toBe(false);
  });
  it('never puts links or domains into the auto-reply greeting', () => {
    expect(greetingName('Aryan Pandya')).toBe('Aryan Pandya');
    expect(greetingName('José O\'Neil')).toBe('José O\'Neil');
    expect(greetingName('Verify at evil.com now')).toBe('there');
    expect(greetingName('<b>x</b>')).toBe('there');
    expect(greetingName('Pay 100 USD')).toBe('there');
  });

  it('retention job deletes old rows and attachments older than 90 days', async () => {
    const now = new Date('2026-11-29T00:00:00Z');
    const calls: { sql: string; args: unknown[] }[] = [];
    const db = { prepare: (sql: string) => ({ bind: (...args: unknown[]) => ({ run: async () => { calls.push({ sql, args }); return { meta: { changes: sql.startsWith('DELETE FROM submissions') ? 3 : 1 } }; } }) }) };
    const deleted: string[][] = [];
    const objects = [
      { key: 'NXK-20260101-0001/a.png', uploaded: new Date('2026-01-01T00:00:00Z') },
      { key: 'NXK-20261120-0001/b.png', uploaded: new Date('2026-11-20T00:00:00Z') }
    ];
    const r2 = { list: async () => ({ objects, truncated: false }), delete: async (keys: string[]) => { deleted.push(keys); } };
    const res = await runRetention({ DB: db, ATTACHMENTS: r2 } as never, now);
    expect(res).toEqual({ submissions: 3, presets: 1, attachments: 1 });
    expect(deleted).toEqual([['NXK-20260101-0001/a.png']]);
    expect(calls[0].args[0]).toBe('2024-11-29T00:00:00.000Z');
  });
});
