export interface Env {
  DB: D1Database;
  ATTACHMENTS: R2Bucket;
  ALLOWED_ORIGIN: string;
  NEXORAKIT_SUPPORT_EMAIL: string;
  NEXORAKIT_SALES_EMAIL: string;
  ACCESS_TEAM_DOMAIN?: string;
  ACCESS_AUD?: string;
  IP_SALT?: string;
  SMTP_HOST?: string;
  SMTP_PORT?: string;
  SMTP_SECURE?: string;
  SMTP_USER?: string;
  SMTP_PASS?: string;
  RESEND_API_KEY?: string;
  TURNSTILE_SECRET_KEY?: string;
  NEXORAKIT_ADMIN_TOKEN?: string;
}

const ALLOWED_REQUEST_TYPES = [
  'business-quote',
  'custom-preset',
  'branded-version',
  'remote-management',
  'support-bug',
  'app-request',
  'feedback',
  'other'
];
const ALLOWED_STATUSES = ['new', 'reviewed', 'in_progress', 'resolved', 'closed'];
const ALLOWED_EXTS = ['png', 'jpg', 'jpeg', 'txt', 'log', 'zip'];
const MAX_ATTACHMENT_BYTES = 5 * 1024 * 1024;

export function sanitizeDisplayName(raw: string): string {
  return raw
    .replace(/[\r\n]/g, ' ')
    .replace(/https?:\/\/\S+/gi, '')
    .trim()
    .slice(0, 80);
}

export function isValidEmail(email: string): boolean {
  return /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(email) && email.length <= 254;
}

export function generateShareCode(): string {
  const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const bytes = new Uint8Array(8);
  crypto.getRandomValues(bytes);
  let code = '';
  for (let i = 0; i < 8; i++) {
    code += chars[bytes[i] % chars.length];
  }
  return `NXK-${code}`;
}

export function sanitizePresetPayload(input: unknown): { apps: string[]; tweaks: string[] } {
  const obj = (typeof input === 'object' && input !== null) ? (input as Record<string, unknown>) : {};
  const apps = Array.isArray(obj.apps)
    ? obj.apps.filter((x): x is string => typeof x === 'string' && /^[a-z0-9-]+$/i.test(x)).slice(0, 120)
    : [];
  const tweaks = Array.isArray(obj.tweaks)
    ? obj.tweaks.filter((x): x is string => typeof x === 'string' && /^[a-z0-9-]+$/i.test(x)).slice(0, 60)
    : [];
  return { apps, tweaks };
}

export function escapeCsvCell(val: unknown): string {
  let str = String(val ?? '');
  if (/^[=+\-@\t\r]/.test(str)) {
    str = `'${str}`;
  }
  if (/[",\n\r]/.test(str)) {
    return `"${str.replace(/"/g, '""')}"`;
  }
  return str;
}

export function constantTimeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

function corsHeaders(origin: string): Record<string, string> {
  return {
    'Access-Control-Allow-Origin': origin,
    'Access-Control-Allow-Methods': 'GET, POST, PATCH, OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type, Authorization',
    'X-Content-Type-Options': 'nosniff'
  };
}

function jsonResponse(data: unknown, status = 200, origin = '*'): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { 'Content-Type': 'application/json', ...corsHeaders(origin) }
  });
}

async function hmacSha256Hex(text: string, salt: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(salt || 'nexorakit-default-salt'),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign']
  );
  const buf = await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(text));
  return Array.from(new Uint8Array(buf)).map(b => b.toString(16).padStart(2, '0')).join('');
}

function base64UrlToUint8Array(b64u: string): Uint8Array {
  const b64 = b64u.replace(/-/g, '+').replace(/_/g, '/').padEnd(Math.ceil(b64u.length / 4) * 4, '=');
  const raw = atob(b64);
  const out = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i++) out[i] = raw.charCodeAt(i);
  return out;
}

async function verifyCloudflareAccessJwt(jwt: string, teamDomain: string, expectedAud: string): Promise<boolean> {
  try {
    const parts = jwt.split('.');
    if (parts.length !== 3) return false;
    const header = JSON.parse(new TextDecoder().decode(base64UrlToUint8Array(parts[0]))) as { kid?: string; alg?: string };
    const payload = JSON.parse(new TextDecoder().decode(base64UrlToUint8Array(parts[1]))) as { aud?: string[]; exp?: number; iss?: string };

    if (header.alg !== 'RS256') return false;
    if (payload.iss !== `https://${teamDomain}`) return false;
    if (!payload.exp || payload.exp * 1000 < Date.now()) return false;
    if (!Array.isArray(payload.aud) || !payload.aud.includes(expectedAud)) return false;

    const certsResp = await fetch(`https://${teamDomain}/cdn-cgi/access/certs`, { cf: { cacheTtl: 300 } } as RequestInit);
    if (!certsResp.ok) return false;
    const certs = (await certsResp.json()) as { keys?: Array<JsonWebKey & { kid?: string }> };
    const jwk = certs.keys?.find(k => k.kid === header.kid);
    if (!jwk) return false;

    const key = await crypto.subtle.importKey('jwk', jwk, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['verify']);
    const data = new TextEncoder().encode(`${parts[0]}.${parts[1]}`);
    const sig = base64UrlToUint8Array(parts[2]);
    return await crypto.subtle.verify('RSASSA-PKCS1-v1_5', key, sig, data);
  } catch {
    return false;
  }
}

async function isAdminAuthorized(request: Request, env: Env): Promise<boolean> {
  const jwt = request.headers.get('Cf-Access-Jwt-Assertion');
  if (jwt && env.ACCESS_TEAM_DOMAIN && env.ACCESS_AUD) {
    if (await verifyCloudflareAccessJwt(jwt, env.ACCESS_TEAM_DOMAIN, env.ACCESS_AUD)) return true;
  }
  const auth = request.headers.get('Authorization') || '';
  if (env.NEXORAKIT_ADMIN_TOKEN && auth.startsWith('Bearer ')) {
    return constantTimeEqual(auth.slice(7), env.NEXORAKIT_ADMIN_TOKEN);
  }
  return false;
}

async function sendNotificationEmail(
  env: Env,
  opts: { to: string; subject: string; text: string; replyTo?: string }
): Promise<boolean> {
  if (env.SMTP_HOST && env.SMTP_USER && env.SMTP_PASS) {
    try {
      const { WorkerMailer } = await import('worker-mailer');
      const port = Number(env.SMTP_PORT || '465');
      const secure = (env.SMTP_SECURE || 'tls').toLowerCase() === 'tls';
      const mailer = await WorkerMailer.connect({
        host: env.SMTP_HOST,
        port,
        secure,
        authType: ['plain', 'login'],
        credentials: { username: env.SMTP_USER, password: env.SMTP_PASS }
      });
      await mailer.send({
        from: { name: 'NexoraKit Support', email: env.NEXORAKIT_SUPPORT_EMAIL },
        to: [{ email: opts.to }],
        reply: opts.replyTo ? { email: opts.replyTo } : undefined,
        subject: opts.subject,
        text: opts.text
      });
      return true;
    } catch (err) {
      console.error('SMTP send failed:', err);
    }
  }

  if (env.RESEND_API_KEY) {
    const resp = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: { Authorization: `Bearer ${env.RESEND_API_KEY}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        from: `NexoraKit <${env.NEXORAKIT_SUPPORT_EMAIL}>`,
        to: [opts.to],
        reply_to: opts.replyTo,
        subject: opts.subject,
        text: opts.text
      })
    });
    return resp.ok;
  }
  return false;
}

/** Atomic per-day counter (no race between concurrent submissions). */
async function nextDailyTicketId(db: D1Database): Promise<string> {
  const now = new Date();
  const ymd = `${now.getUTCFullYear()}${String(now.getUTCMonth() + 1).padStart(2, '0')}${String(now.getUTCDate()).padStart(2, '0')}`;
  const row = await db
    .prepare('INSERT INTO ticket_counters (day, n) VALUES (?, 1) ON CONFLICT(day) DO UPDATE SET n = n + 1 RETURNING n')
    .bind(ymd)
    .first<{ n: number }>();
  if (!row) throw new Error('ticket counter unavailable');
  return `NXK-${ymd}-${String(row.n).padStart(4, '0')}`;
}

/** Name used in the auto-reply: letters, spaces and . ' - only, so it cannot carry links or markup. */
export function greetingName(name: string): string {
  return /^[\p{L}\p{M} .'-]{1,60}$/u.test(name) && !/\.[a-z]{2,}/i.test(name) ? name : 'there';
}

export default {
  async fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const origin = env.ALLOWED_ORIGIN || 'https://nexorakit.nexoraonesolution.com';
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: corsHeaders(origin) });
    }

    try {
      const url = new URL(request.url);

      // 1. Contact Form Submission
      if (url.pathname === '/api/contact' && request.method === 'POST') {
        const formData = await request.formData();
        if (String(formData.get('website') || '').trim()) {
          return jsonResponse({ error: 'Spam detected' }, 400, origin);
        }

        // Fail closed if Turnstile secret is missing
        if (!env.TURNSTILE_SECRET_KEY) {
          return jsonResponse({ error: 'Form verification is not configured.' }, 503, origin);
        }
        const token = String(formData.get('cf-turnstile-response') || '');
        const verifyResp = await fetch('https://challenges.cloudflare.com/turnstile/v0/siteverify', {
          method: 'POST',
          headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
          body: new URLSearchParams({
            secret: env.TURNSTILE_SECRET_KEY,
            response: token,
            remoteip: request.headers.get('CF-Connecting-IP') || ''
          })
        });
        const verifyData = (await verifyResp.json()) as { success?: boolean };
        if (!verifyData.success) {
          return jsonResponse({ error: 'Turnstile verification failed.' }, 403, origin);
        }

        const ip = request.headers.get('CF-Connecting-IP') || '0.0.0.0';
        const ipHash = await hmacSha256Hex(ip, env.IP_SALT || '');
        const oneHourAgo = new Date(Date.now() - 3600 * 1000).toISOString();
        const recent = await env.DB.prepare('SELECT COUNT(*) as cnt FROM submissions WHERE ip_hash = ? AND created_at >= ?')
          .bind(ipHash, oneHourAgo).first<{ cnt: number }>();
        if (recent && recent.cnt >= 5) {
          return jsonResponse({ error: 'Rate limit exceeded (max 5 submissions/hour).' }, 429, origin);
        }

        const name = sanitizeDisplayName(String(formData.get('name') || ''));
        const email = String(formData.get('email') || '').trim().toLowerCase();
        const requestType = String(formData.get('request_type') || 'support-bug').trim();
        const message = String(formData.get('message') || '').trim().slice(0, 4000);
        const consent = String(formData.get('consent') || '') === 'true';

        if (!name || !isValidEmail(email) || !message || !consent) {
          return jsonResponse({ error: 'Valid name, email, message, and consent are required.' }, 400, origin);
        }
        if (!ALLOWED_REQUEST_TYPES.includes(requestType)) {
          return jsonResponse({ error: 'Invalid request_type.' }, 400, origin);
        }

        let attachmentKey: string | null = null;
        let attachmentType: string | null = null;
        const file = formData.get('attachment');
        if (file && typeof file === 'object' && 'arrayBuffer' in file && file.size > 0) {
          if (file.size > MAX_ATTACHMENT_BYTES) {
            return jsonResponse({ error: 'Attachment exceeds 5 MB limit.' }, 400, origin);
          }
          const ext = (file.name.split('.').pop() || '').toLowerCase();
          if (!ALLOWED_EXTS.includes(ext)) {
            return jsonResponse({ error: 'Allowed attachment types: png, jpg, txt, log, zip.' }, 400, origin);
          }
          attachmentType = file.type || 'application/octet-stream';
          const safeName = file.name.replace(/[^a-zA-Z0-9._-]/g, '_');
          const id = await nextDailyTicketId(env.DB);
          attachmentKey = `${id}/${safeName}`;
          await env.ATTACHMENTS.put(attachmentKey, await file.arrayBuffer(), {
            httpMetadata: { contentType: attachmentType }
          });

          const now = new Date().toISOString();
          const emailHash = await hmacSha256Hex(email, env.IP_SALT || '');
          await env.DB.prepare(
            `INSERT INTO submissions (id, created_at, name, email, email_hash, phone, company, request_type, pc_count, os, app_version, message, attachment_key, attachment_type, consent_at, email_status, status, ip_hash)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'queued', 'new', ?)`
          ).bind(
            id, now, name, email, emailHash,
            String(formData.get('phone') || '').trim().slice(0, 40) || null,
            String(formData.get('company') || '').trim().slice(0, 120) || null,
            requestType, formData.get('pc_count') ? Number(formData.get('pc_count')) : null,
            String(formData.get('os') || '').trim().slice(0, 80) || null,
            String(formData.get('app_version') || '').trim().slice(0, 30) || null,
            message, attachmentKey, attachmentType, now, ipHash
          ).run();

          return queueEmailsAndRespond(env, ctx, { id, name, email, emailHash, requestType, message, attachmentKey, origin });
        }

        const id = await nextDailyTicketId(env.DB);
        const now = new Date().toISOString();
        const emailHash = await hmacSha256Hex(email, env.IP_SALT || '');
        await env.DB.prepare(
          `INSERT INTO submissions (id, created_at, name, email, email_hash, phone, company, request_type, pc_count, os, app_version, message, attachment_key, attachment_type, consent_at, email_status, status, ip_hash)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL, ?, 'queued', 'new', ?)`
        ).bind(
          id, now, name, email, emailHash,
          String(formData.get('phone') || '').trim().slice(0, 40) || null,
          String(formData.get('company') || '').trim().slice(0, 120) || null,
          requestType, formData.get('pc_count') ? Number(formData.get('pc_count')) : null,
          String(formData.get('os') || '').trim().slice(0, 80) || null,
          String(formData.get('app_version') || '').trim().slice(0, 30) || null,
          message, now, ipHash
        ).run();

        return queueEmailsAndRespond(env, ctx, { id, name, email, emailHash, requestType, message, attachmentKey: null, origin });
      }

      // 2. Share Codes (NXK-XXXXXXXX)
      if (url.pathname === '/api/presets' && request.method === 'POST') {
        const ip = request.headers.get('CF-Connecting-IP') || '0.0.0.0';
        const ipHash = await hmacSha256Hex(ip, env.IP_SALT || '');
        const oneHourAgo = new Date(Date.now() - 3600 * 1000).toISOString();
        const recent = await env.DB.prepare('SELECT COUNT(*) as cnt FROM shared_presets WHERE ip_hash = ? AND created_at >= ?')
          .bind(ipHash, oneHourAgo).first<{ cnt: number }>();
        if (recent && recent.cnt >= 20) {
          return jsonResponse({ error: 'Rate limit exceeded for preset sharing.' }, 429, origin);
        }

        const body = await request.json();
        const sanitized = sanitizePresetPayload(body);
        if (sanitized.apps.length === 0 && sanitized.tweaks.length === 0) {
          return jsonResponse({ error: 'Preset must include at least one valid app or tweak ID.' }, 400, origin);
        }

        let code = generateShareCode();
        for (let attempt = 0; attempt < 5; attempt++) {
          const exists = await env.DB.prepare('SELECT code FROM shared_presets WHERE code = ?').bind(code).first();
          if (!exists) break;
          code = generateShareCode();
        }
        const now = new Date();
        const expires = new Date(now.getTime() + 90 * 24 * 3600 * 1000);
        await env.DB.prepare('INSERT INTO shared_presets (code, preset_json, ip_hash, created_at, expires_at) VALUES (?, ?, ?, ?, ?)')
          .bind(code, JSON.stringify(sanitized), ipHash, now.toISOString(), expires.toISOString()).run();

        return jsonResponse({ ok: true, code, expires_at: expires.toISOString() }, 201, origin);
      }

      if (url.pathname.startsWith('/api/presets/') && request.method === 'GET') {
        const code = url.pathname.replace('/api/presets/', '').trim().toUpperCase();
        const row = await env.DB.prepare('SELECT preset_json, expires_at FROM shared_presets WHERE code = ?')
          .bind(code).first<{ preset_json: string; expires_at: string }>();
        if (!row || new Date(row.expires_at) < new Date()) {
          return jsonResponse({ error: 'Share code not found or expired.' }, 404, origin);
        }
        return jsonResponse({ code, ...JSON.parse(row.preset_json) }, 200, origin);
      }

      // 3. Admin Endpoints
      if (url.pathname.startsWith('/api/admin/')) {
        if (!(await isAdminAuthorized(request, env))) {
          return jsonResponse({ error: 'Unauthorized' }, 401, origin);
        }
        if (url.pathname === '/api/admin/submissions' && request.method === 'GET') {
          const rows = await env.DB.prepare('SELECT * FROM submissions ORDER BY created_at DESC LIMIT 200').all();
          return jsonResponse({ submissions: rows.results }, 200, origin);
        }
        if (url.pathname.startsWith('/api/admin/submissions/') && request.method === 'PATCH') {
          const id = url.pathname.replace('/api/admin/submissions/', '').trim();
          const body = (await request.json()) as { status?: string };
          if (!body.status || !ALLOWED_STATUSES.includes(body.status)) {
            return jsonResponse({ error: 'Invalid status value.' }, 400, origin);
          }
          await env.DB.prepare('UPDATE submissions SET status = ? WHERE id = ?').bind(body.status, id).run();
          return jsonResponse({ ok: true, id, status: body.status }, 200, origin);
        }
        if (url.pathname === '/api/admin/export.csv' && request.method === 'GET') {
          const rows = await env.DB.prepare('SELECT id, created_at, name, email, company, request_type, status FROM submissions ORDER BY created_at DESC').all();
          const header = 'id,created_at,name,email,company,request_type,status';
          const lines = rows.results.map((r: Record<string, unknown>) =>
            [r.id, r.created_at, r.name, r.email, r.company, r.request_type, r.status].map(escapeCsvCell).join(',')
          );
          return new Response([header, ...lines].join('\n'), {
            headers: {
              'Content-Type': 'text/csv; charset=utf-8',
              'Content-Disposition': 'attachment; filename="nexorakit-submissions.csv"',
              'X-Content-Type-Options': 'nosniff'
            }
          });
        }
      }

      return jsonResponse({ error: 'Not found' }, 404, origin);
    } catch {
      return jsonResponse({ error: 'Invalid request' }, 400, origin);
    }
  },

  async scheduled(_controller: ScheduledController, env: Env, ctx: ExecutionContext): Promise<void> {
    ctx.waitUntil(runRetention(env).then((r) => console.log('retention', JSON.stringify(r))));
  }
};

/** Daily retention job (cron): matches the promises on /privacy. */
export async function runRetention(env: Env, now = new Date()): Promise<{ submissions: number; presets: number; attachments: number }> {
  const twoYearsAgo = new Date(now.getTime() - 730 * 24 * 3600 * 1000).toISOString();
  const ninetyDaysAgo = new Date(now.getTime() - 90 * 24 * 3600 * 1000);

  const subs = await env.DB.prepare('DELETE FROM submissions WHERE created_at < ?').bind(twoYearsAgo).run();
  const presets = await env.DB.prepare('DELETE FROM shared_presets WHERE expires_at < ?').bind(now.toISOString()).run();

  let attachments = 0;
  let cursor: string | undefined;
  do {
    const page = await env.ATTACHMENTS.list({ cursor, limit: 500 });
    const old = page.objects.filter((o) => o.uploaded < ninetyDaysAgo).map((o) => o.key);
    if (old.length) {
      await env.ATTACHMENTS.delete(old);
      attachments += old.length;
    }
    cursor = page.truncated ? page.cursor : undefined;
  } while (cursor);

  if (attachments) {
    await env.DB.prepare('UPDATE submissions SET attachment_key = NULL WHERE attachment_key IS NOT NULL AND created_at < ?')
      .bind(ninetyDaysAgo.toISOString()).run();
  }
  return { submissions: subs.meta.changes ?? 0, presets: presets.meta.changes ?? 0, attachments };
}

async function queueEmailsAndRespond(
  env: Env,
  ctx: ExecutionContext,
  info: { id: string; name: string; email: string; emailHash: string; requestType: string; message: string; attachmentKey: string | null; origin: string }
): Promise<Response> {
  const oneDayAgo = new Date(Date.now() - 24 * 3600 * 1000).toISOString();
  const autoRepliesToday = await env.DB.prepare(
    'SELECT COUNT(*) as cnt FROM submissions WHERE email_hash = ? AND created_at >= ? AND id != ?'
  ).bind(info.emailHash, oneDayAgo, info.id).first<{ cnt: number }>();

  const teamTo = ['business-quote', 'branded-version', 'remote-management'].includes(info.requestType)
    ? (env.NEXORAKIT_SALES_EMAIL || env.NEXORAKIT_SUPPORT_EMAIL)
    : env.NEXORAKIT_SUPPORT_EMAIL;

  ctx.waitUntil((async () => {
    let sentOk = true;
    if (!autoRepliesToday || autoRepliesToday.cnt === 0) {
      const ackOk = await sendNotificationEmail(env, {
        to: info.email,
        subject: `[${info.id}] We received your NexoraKit request`,
        text: `Hi ${greetingName(info.name)},\n\nThank you for contacting NexoraOne Solution. Your reference ID is ${info.id}.\nWe will reply within 1 business day.\n\n- NexoraKit Support`
      });
      sentOk = sentOk && ackOk;
    }
    const teamOk = await sendNotificationEmail(env, {
      to: teamTo,
      replyTo: info.email,
      subject: `[${info.id}] New ${info.requestType} request`,
      text: `Ticket: ${info.id}\nName: ${info.name}\nEmail: ${info.email}\nType: ${info.requestType}\nAttachment: ${info.attachmentKey || 'None'}\n\nMessage:\n${info.message}`
    });
    sentOk = sentOk && teamOk;
    await env.DB.prepare('UPDATE submissions SET email_status = ? WHERE id = ?')
      .bind(sentOk ? 'sent' : 'failed', info.id).run();
  })());

  return jsonResponse({ ok: true, id: info.id }, 201, info.origin);
}
