export interface Env {
  DB: D1Database;
  ATTACHMENTS: R2Bucket;
  ALLOWED_ORIGIN: string;
  NEXORAKIT_SUPPORT_EMAIL: string;
  NEXORAKIT_SALES_EMAIL: string;
  SMTP_HOST?: string;
  SMTP_PORT?: string;
  SMTP_SECURE?: string;
  SMTP_USER?: string;
  SMTP_PASS?: string;
  RESEND_API_KEY?: string;
  TURNSTILE_SECRET_KEY?: string;
  NEXORAKIT_ADMIN_TOKEN?: string;
}

export function generateTicketId(date = new Date()): string {
  const yyyy = date.getUTCFullYear();
  const mm = String(date.getUTCMonth() + 1).padStart(2, '0');
  const dd = String(date.getUTCDate()).padStart(2, '0');
  const rand = String(Math.floor(1000 + Math.random() * 9000));
  return `NXK-${yyyy}${mm}${dd}-${rand}`;
}

export function generateShareCode(): string {
  const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  let code = '';
  for (let i = 0; i < 4; i++) {
    code += chars[Math.floor(Math.random() * chars.length)];
  }
  return `NXK-${code}`;
}

export function sanitizePresetPayload(input: unknown): { apps: string[]; tweaks: string[] } {
  const obj = (typeof input === 'object' && input !== null) ? (input as Record<string, unknown>) : {};
  const apps = Array.isArray(obj.apps) ? obj.apps.filter((x): x is string => typeof x === 'string').slice(0, 120) : [];
  const tweaks = Array.isArray(obj.tweaks) ? obj.tweaks.filter((x): x is string => typeof x === 'string').slice(0, 60) : [];
  return { apps, tweaks };
}

export function escapeCsvCell(val: unknown): string {
  const str = String(val ?? '');
  if (/[",\n\r]/.test(str)) {
    return `"${str.replace(/"/g, '""')}"`;
  }
  return str;
}

function corsHeaders(origin: string): Record<string, string> {
  return {
    'Access-Control-Allow-Origin': origin,
    'Access-Control-Allow-Methods': 'GET, POST, PATCH, OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type, Authorization'
  };
}

function jsonResponse(data: unknown, status = 200, origin = '*'): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { 'Content-Type': 'application/json', ...corsHeaders(origin) }
  });
}

async function sha256Hex(text: string): Promise<string> {
  const buf = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text));
  return Array.from(new Uint8Array(buf)).map(b => b.toString(16).padStart(2, '0')).join('');
}

async function sendNotificationEmail(
  env: Env,
  opts: { to: string; subject: string; text: string; replyTo?: string }
): Promise<void> {
  // 1. Primary: SMTP via worker-mailer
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
      return;
    } catch (err) {
      console.error('SMTP send failed, trying Resend backup:', err);
    }
  }

  // 2. Backup: Resend API
  if (env.RESEND_API_KEY) {
    await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${env.RESEND_API_KEY}`,
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({
        from: `NexoraKit <${env.NEXORAKIT_SUPPORT_EMAIL}>`,
        to: [opts.to],
        reply_to: opts.replyTo,
        subject: opts.subject,
        text: opts.text
      })
    });
  }
}

function isAdminAuthorized(request: Request, env: Env): boolean {
  if (request.headers.get('Cf-Access-Authenticated-User-Email')) return true;
  const auth = request.headers.get('Authorization') || '';
  if (env.NEXORAKIT_ADMIN_TOKEN && auth === `Bearer ${env.NEXORAKIT_ADMIN_TOKEN}`) return true;
  return false;
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const origin = env.ALLOWED_ORIGIN || '*';
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: corsHeaders(origin) });
    }

    const url = new URL(request.url);

    // 1. Contact Form Submission
    if (url.pathname === '/api/contact' && request.method === 'POST') {
      const formData = await request.formData();
      const honeypot = String(formData.get('website') || '').trim();
      if (honeypot) {
        return jsonResponse({ error: 'Spam detected' }, 400, origin);
      }

      if (env.TURNSTILE_SECRET_KEY) {
        const token = String(formData.get('cf-turnstile-response') || '');
        const verifyResp = await fetch('https://challenges.cloudflare.com/turnstile/v0/siteverify', {
          method: 'POST',
          headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
          body: new URLSearchParams({ secret: env.TURNSTILE_SECRET_KEY, response: token })
        });
        const verifyData = (await verifyResp.json()) as { success?: boolean };
        if (!verifyData.success) {
          return jsonResponse({ error: 'Turnstile verification failed' }, 403, origin);
        }
      }

      const ip = request.headers.get('CF-Connecting-IP') || '0.0.0.0';
      const ipHash = await sha256Hex(ip);
      const oneHourAgo = new Date(Date.now() - 3600 * 1000).toISOString();
      const recent = await env.DB.prepare(
        'SELECT COUNT(*) as cnt FROM submissions WHERE ip_hash = ? AND created_at >= ?'
      ).bind(ipHash, oneHourAgo).first<{ cnt: number }>();

      if (recent && recent.cnt >= 5) {
        return jsonResponse({ error: 'Rate limit exceeded (max 5 submissions/hour).' }, 429, origin);
      }

      const name = String(formData.get('name') || '').trim();
      const email = String(formData.get('email') || '').trim();
      const requestType = String(formData.get('request_type') || 'support-bug').trim();
      const message = String(formData.get('message') || '').trim();

      if (!name || !email || !message) {
        return jsonResponse({ error: 'Name, email, and message are required.' }, 400, origin);
      }

      const id = generateTicketId();
      const now = new Date().toISOString();
      const phone = String(formData.get('phone') || '').trim() || null;
      const company = String(formData.get('company') || '').trim() || null;
      const pcCountRaw = formData.get('pc_count');
      const pcCount = pcCountRaw ? Number(pcCountRaw) : null;
      const os = String(formData.get('os') || '').trim() || null;
      const appVersion = String(formData.get('app_version') || '').trim() || null;

      let attachmentKey: string | null = null;
      const file = formData.get('attachment');
      if (file && typeof file === 'object' && 'arrayBuffer' in file && file.size > 0 && file.size <= 10 * 1024 * 1024) {
        attachmentKey = `${id}/${file.name}`;
        await env.ATTACHMENTS.put(attachmentKey, await file.arrayBuffer());
      }

      await env.DB.prepare(
        `INSERT INTO submissions (id, created_at, name, email, phone, company, request_type, pc_count, os, app_version, message, attachment_key, status, ip_hash)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'new', ?)`
      ).bind(id, now, name, email, phone, company, requestType, pcCount, os, appVersion, message, attachmentKey, ipHash).run();

      const teamTo = ['business-quote', 'branded-version', 'remote-management'].includes(requestType)
        ? (env.NEXORAKIT_SALES_EMAIL || env.NEXORAKIT_SUPPORT_EMAIL)
        : env.NEXORAKIT_SUPPORT_EMAIL;

      await sendNotificationEmail(env, {
        to: email,
        subject: `[${id}] We received your NexoraKit request`,
        text: `Hi ${name},\n\nThank you for contacting NexoraOne Solution. Your request ID is ${id}.\n\nType: ${requestType}\nSummary: ${message.slice(0, 300)}\n\nWe will reply within 1 business day.\n\n— NexoraKit Support`
      });

      await sendNotificationEmail(env, {
        to: teamTo,
        replyTo: email,
        subject: `[${id}] New ${requestType} from ${name}`,
        text: `Ticket: ${id}\nName: ${name}\nEmail: ${email}\nPhone: ${phone || '-'}\nCompany: ${company || '-'}\nPCs: ${pcCount || '-'}\nOS: ${os || '-'} | Version: ${appVersion || '-'}\nAttachment: ${attachmentKey || 'None'}\n\nMessage:\n${message}`
      });

      return jsonResponse({ ok: true, id }, 201, origin);
    }

    // 2. Share Codes (NXK-7F3K)
    if (url.pathname === '/api/presets' && request.method === 'POST') {
      const body = await request.json();
      const sanitized = sanitizePresetPayload(body);
      if (sanitized.apps.length === 0 && sanitized.tweaks.length === 0) {
        return jsonResponse({ error: 'Preset must include at least one app or tweak ID.' }, 400, origin);
      }
      const code = generateShareCode();
      const now = new Date();
      const expires = new Date(now.getTime() + 90 * 24 * 3600 * 1000);
      await env.DB.prepare(
        'INSERT INTO shared_presets (code, preset_json, created_at, expires_at) VALUES (?, ?, ?, ?)'
      ).bind(code, JSON.stringify(sanitized), now.toISOString(), expires.toISOString()).run();

      return jsonResponse({ ok: true, code, expires_at: expires.toISOString() }, 201, origin);
    }

    if (url.pathname.startsWith('/api/presets/') && request.method === 'GET') {
      const code = url.pathname.replace('/api/presets/', '').trim().toUpperCase();
      const row = await env.DB.prepare(
        'SELECT preset_json, expires_at FROM shared_presets WHERE code = ?'
      ).bind(code).first<{ preset_json: string; expires_at: string }>();
      if (!row || new Date(row.expires_at) < new Date()) {
        return jsonResponse({ error: 'Share code not found or expired.' }, 404, origin);
      }
      return jsonResponse({ code, ...JSON.parse(row.preset_json) }, 200, origin);
    }

    // 3. Admin Endpoints (Cloudflare Access / Admin Token)
    if (url.pathname.startsWith('/api/admin/')) {
      if (!isAdminAuthorized(request, env)) {
        return jsonResponse({ error: 'Unauthorized' }, 401, origin);
      }
      if (url.pathname === '/api/admin/submissions' && request.method === 'GET') {
        const rows = await env.DB.prepare('SELECT * FROM submissions ORDER BY created_at DESC LIMIT 200').all();
        return jsonResponse({ submissions: rows.results }, 200, origin);
      }
      if (url.pathname.startsWith('/api/admin/submissions/') && request.method === 'PATCH') {
        const id = url.pathname.replace('/api/admin/submissions/', '').trim();
        const body = (await request.json()) as { status?: string };
        await env.DB.prepare('UPDATE submissions SET status = ? WHERE id = ?').bind(body.status || 'reviewed', id).run();
        return jsonResponse({ ok: true, id }, 200, origin);
      }
      if (url.pathname === '/api/admin/export.csv' && request.method === 'GET') {
        const rows = await env.DB.prepare('SELECT id, created_at, name, email, company, request_type, status FROM submissions ORDER BY created_at DESC').all();
        const header = 'id,created_at,name,email,company,request_type,status';
        const lines = rows.results.map((r: Record<string, unknown>) =>
          [r.id, r.created_at, r.name, r.email, r.company, r.request_type, r.status].map(escapeCsvCell).join(',')
        );
        return new Response([header, ...lines].join('\n'), {
          headers: { 'Content-Type': 'text/csv; charset=utf-8', 'Content-Disposition': 'attachment; filename="nexorakit-submissions.csv"' }
        });
      }
    }

    return jsonResponse({ error: 'Not found' }, 404, origin);
  }
};
