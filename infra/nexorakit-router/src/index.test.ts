import { describe, it, expect } from 'vitest';
import { detectTarget } from './index';

describe('nexorakit-router detectTarget', () => {
  it('routes PowerShell User-Agent to win', () => {
    const req = new Request('https://nexorakit.nexoraonesolution.com/', {
      headers: { 'User-Agent': 'Mozilla/5.0 (Windows NT; PowerShell/5.1)' }
    });
    expect(detectTarget(req)).toBe('win');
  });

  it('routes curl User-Agent to sh', () => {
    const req = new Request('https://nexorakit.nexoraonesolution.com/', {
      headers: { 'User-Agent': 'curl/8.5.0' }
    });
    expect(detectTarget(req)).toBe('sh');
  });

  it('routes ?os=win and ?os=sh overrides', () => {
    expect(detectTarget(new Request('https://nexorakit.nexoraonesolution.com/?os=win'))).toBe('win');
    expect(detectTarget(new Request('https://nexorakit.nexoraonesolution.com/?os=sh'))).toBe('sh');
  });

  it('routes browser User-Agent to browser', () => {
    const req = new Request('https://nexorakit.nexoraonesolution.com/', {
      headers: { 'User-Agent': 'Mozilla/5.0 Chrome/130.0.0.0' }
    });
    expect(detectTarget(req)).toBe('browser');
  });
});
