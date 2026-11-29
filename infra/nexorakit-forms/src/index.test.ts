import { describe, it, expect } from 'vitest';
import { generateTicketId, generateShareCode, sanitizePresetPayload, escapeCsvCell } from './index';

describe('nexorakit-forms helpers', () => {
  it('generates NXK-YYYYMMDD-XXXX ticket IDs', () => {
    const id = generateTicketId(new Date('2026-11-29T12:00:00Z'));
    expect(id).toMatch(/^NXK-20261129-\d{4}$/);
  });

  it('generates NXK-XXXX share codes', () => {
    expect(generateShareCode()).toMatch(/^NXK-[A-Z2-9]{4}$/);
  });

  it('sanitizes preset payloads to strip non-app/tweak personal fields', () => {
    const out = sanitizePresetPayload({ apps: ['7zip', 'git'], tweaks: ['disable-bing-search'], email: 'secret@example.com' });
    expect(out).toEqual({ apps: ['7zip', 'git'], tweaks: ['disable-bing-search'] });
  });

  it('escapes CSV cells properly', () => {
    expect(escapeCsvCell('Hello, "World"')).toBe('"Hello, ""World"""');
  });
});
