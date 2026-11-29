import { describe, it, expect } from 'vitest';
import { generateShareCode, sanitizePresetPayload, escapeCsvCell, sanitizeDisplayName, isValidEmail, constantTimeEqual, greetingName } from './index';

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
});