export interface Env {
  GITHUB_REPO: string;
  PAGES_ORIGIN: string;
}

export function detectTarget(request: Request): 'win' | 'sh' | 'browser' {
  const url = new URL(request.url);
  const osParam = url.searchParams.get('os')?.toLowerCase();
  if (osParam === 'win') return 'win';
  if (osParam === 'sh') return 'sh';
  if (url.pathname === '/sh') return 'sh';

  const ua = request.headers.get('User-Agent') || '';
  if (ua.includes('PowerShell')) return 'win';
  if (/^(curl|Wget)\b/i.test(ua)) return 'sh';

  return 'browser';
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const target = detectTarget(request);
    const url = new URL(request.url);

    if (target === 'browser') {
      return fetch(request);
    }

    const scriptName = target === 'win' ? 'get.ps1' : 'get.sh';
    const releaseUrl = `https://github.com/${env.GITHUB_REPO}/releases/latest/download/${scriptName}`;

    const resp = await fetch(releaseUrl, { cf: { cacheTtl: 300, cacheEverything: true } } as RequestInit);
    if (!resp.ok) {
      return new Response(`Failed to fetch ${scriptName} from latest release`, {
        status: 502,
        headers: { 'X-Content-Type-Options': 'nosniff' }
      });
    }

    return new Response(resp.body, {
      status: 200,
      headers: {
        'Content-Type': 'text/plain; charset=utf-8',
        'Cache-Control': 'public, max-age=300',
        'X-Content-Type-Options': 'nosniff',
        'X-NexoraKit-Target': target
      }
    });
  }
};
