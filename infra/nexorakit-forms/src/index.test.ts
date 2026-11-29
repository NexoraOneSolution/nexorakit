import { describe, it, expect } from 'vitest';
import { generateShareCode, sanitizePresetPayload, escapeCsvCell, sanitizeDisplayName, isValidEmail, constantTimeEqual } from './index';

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
});
