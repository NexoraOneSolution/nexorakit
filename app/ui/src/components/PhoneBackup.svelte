<script lang="ts">
  import { invoke } from '@tauri-apps/api/core';
  import qrcode from 'qrcode-generator';
  import Icon from './Icon.svelte';
  import { inTauri } from '../lib/tauri';
  import { revealPath } from '../lib/tools';
  import { toasts } from '../lib/toasts.svelte';
  import { fmtBytes } from '../lib/format';

  interface Transfer { device: string; bytes: number; total: number | null; sending: boolean }
  interface PbEvent { at: number; kind: 'ok' | 'info' | 'error'; text: string }
  interface Status {
    running: boolean;
    port: number;
    pcName: string;
    wifiIp: string | null;
    link: string | null;
    folder: string;
    transfer: Transfer | null;
    events: PbEvent[];
  }
  interface Entry { device: string; name: string; size: number; modified: number; path: string }

  let status = $state<Status | null>(null);
  let list = $state<{ folder: string; backups: Entry[] } | null>(null);
  let busy = $state(false);
  let cableBusy = $state(false);
  let lastOkAt = 0;

  // QR code as a grid of squares: no images, no network, nothing outside this component.
  const qr = $derived.by(() => {
    if (!status?.link) return null;
    const q = qrcode(0, 'M');
    q.addData(status.link);
    q.make();
    const n = q.getModuleCount();
    let d = '';
    for (let r = 0; r < n; r++) for (let c = 0; c < n; c++) if (q.isDark(r, c)) d += `M${c + 4},${r + 4}h1v1h-1z`;
    return { size: n + 8, d };
  });

  async function refreshList() {
    if (!inTauri) return;
    try { list = await invoke('phone_backup_list'); } catch { /* folder not made yet */ }
  }

  async function poll() {
    if (!inTauri) return;
    try {
      status = await invoke<Status>('phone_backup_status');
      const newestOk = status.events.find((e) => e.kind === 'ok');
      if (newestOk && newestOk.at > lastOkAt) {
        if (lastOkAt) toasts.push('success', 'Phone backup', newestOk.text);
        lastOkAt = newestOk.at;
        refreshList();
      }
    } catch { /* ignore */ }
  }

  $effect(() => {
    poll();
    refreshList();
    const t = setInterval(() => { if (status?.running) poll(); }, 1000);
    return () => clearInterval(t);
  });

  async function start() {
    if (!inTauri) { toasts.push('warning', 'Desktop app only', 'Phone backup works inside the NexoraOne Kit desktop app.'); return; }
    busy = true;
    try {
      status = await invoke<Status>('phone_backup_start');
      lastOkAt = Math.max(lastOkAt, ...status.events.filter((e) => e.kind === 'ok').map((e) => e.at), 1);
    } catch (e) {
      toasts.push('error', 'Could not start phone backup', String(e));
    } finally {
      busy = false;
    }
  }

  async function stop() {
    await invoke('phone_backup_stop').catch(() => {});
    await poll();
  }

  async function cable() {
    cableBusy = true;
    try {
      const r = await invoke<{ phone: string }>('phone_backup_cable');
      toasts.push('success', `Opened on ${r.phone}`, 'Choose what to back up on the phone, set a password and tap Back up.');
    } catch (e) {
      toasts.push('warning', 'USB cable', String(e));
    } finally {
      cableBusy = false;
      poll();
    }
  }

  const when = (s: number) => new Date(s * 1000).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' });
  const pct = (t: Transfer) => (t.total ? Math.round((t.bytes / t.total) * 100) : null);
</script>

<section class="card">
  <h3><Icon name="remote" size={16} /> Back up a phone to this PC</h3>
  <p class="muted small hint">
    Saves an Android phone's backup straight onto this PC, over Wi-Fi or a USB cable. The phone encrypts it with your password
    first, so this PC only stores a locked file. You can also restore it to the phone from here later. The phone needs the
    NexoraOne Kit Android app.
  </p>

  {#if !status?.running}
    {#if status?.events?.length}
      <p class="small stopped">{status.events[0].text}</p>
      <p class="muted small">A phone that was linked before must scan the new QR code: each session uses a new key.</p>
    {/if}
    <button class="btn primary" disabled={busy} onclick={start}><Icon name="remote" size={15} /> {busy ? 'Starting...' : 'Connect a phone'}</button>
  {:else}
    <div class="pair">
      {#if qr}
        <div class="qrbox">
          <svg viewBox="0 0 {qr.size} {qr.size}" width="196" height="196" shape-rendering="crispEdges" role="img" aria-label="QR code for the NexoraOne Kit app">
            <rect width={qr.size} height={qr.size} fill="#fff" />
            <path d={qr.d} fill="#000" />
          </svg>
          <span class="muted small">Changes every time. Only show it to your own phone.</span>
        </div>
      {/if}
      <div class="steps">
        <p class="small ready">Ready on {status.wifiIp?.split(',').join(', ') ?? 'USB cable only'}{status.wifiIp ? `, port ${status.port}` : ''}.</p>
        <p class="small"><b>Wi-Fi:</b> on the phone open NexoraOne Kit › Backup › <i>My PC</i> › <i>Scan the QR code</i>. Phone and PC must be on the same network.
          {#if !qr}<span class="bad">This PC has no network address right now; use the USB cable.</span>{/if}</p>
        <p class="small"><b>USB cable:</b> plug the phone in with USB debugging on, then:</p>
        <button class="btn" disabled={cableBusy} onclick={cable}><Icon name="external" size={15} /> {cableBusy ? 'Connecting...' : 'Connect by USB cable'}</button>
        <p class="muted small">Keep this page open until the phone says the backup is saved; it stops by itself after 30 minutes without a phone.
          If Windows asks whether NexoraOne Kit may use the network, allow it. If the phone says it cannot reach this PC, the router
          may keep Wi-Fi devices apart (guest Wi-Fi or "AP isolation"): use the USB cable instead.</p>
        <button class="btn ghost" onclick={stop}><Icon name="stop" size={15} /> Stop</button>
      </div>
    </div>

    {#if status.transfer}
      {@const p = pct(status.transfer)}
      <div class="xfer small">
        {status.transfer.sending ? 'Sending to' : 'Receiving from'} {status.transfer.device}: {fmtBytes(status.transfer.bytes)}{p !== null ? ` (${p}%)` : ''}
        <div class="bar"><div style="width:{p ?? 100}%" class:indet={p === null}></div></div>
      </div>
    {/if}

    {#if status.events.length}
      <ul class="events small">
        {#each status.events.slice(0, 5) as e (e.at + e.text)}
          <li class={e.kind}>{e.text}</li>
        {/each}
      </ul>
    {/if}
  {/if}

  {#if list && list.backups.length}
    <h4 class="small">Phone backups on this PC</h4>
    <ul class="files small">
      {#each list.backups.slice(0, 8) as b (b.path)}
        <li><span><b>{b.device}</b> · {b.name}</span><span class="muted">{fmtBytes(b.size)} · {when(b.modified)}</span></li>
      {/each}
    </ul>
    <button class="btn ghost" onclick={() => list && revealPath(list.backups[0].path)}><Icon name="file" size={15} /> Open folder</button>
  {/if}
</section>

<style>
  h3 { display: flex; align-items: center; gap: 8px; margin: 0 0 10px; font-size: 15px; }
  h4 { margin: 14px 0 6px; }
  .hint { margin: 0 0 12px; line-height: 1.45; }
  .pair { display: flex; flex-wrap: wrap; gap: 18px; align-items: flex-start; }
  .qrbox { display: grid; gap: 6px; justify-items: center; max-width: 210px; text-align: center; }
  .qrbox svg { border-radius: 8px; border: 1px solid var(--border); background: #fff; }
  .steps { display: grid; gap: 8px; justify-items: start; flex: 1; min-width: 240px; }
  .steps p { margin: 0; line-height: 1.45; }
  .xfer { margin-top: 12px; }
  .bar { height: 6px; border-radius: 3px; background: var(--surface-2); overflow: hidden; margin-top: 6px; }
  .bar div { height: 100%; background: var(--accent); transition: width .3s; }
  .bar div.indet { opacity: .5; animation: pulse 1.2s infinite alternate; }
  @keyframes pulse { from { opacity: .3; } to { opacity: .8; } }
  .events { list-style: none; padding: 0; margin: 12px 0 0; display: grid; gap: 4px; }
  .events .ok { color: var(--ok, #16a34a); }
  .events .error { color: var(--danger); }
  .events .info { color: var(--text-2); }
  .files { list-style: none; padding: 0; margin: 0 0 10px; display: grid; gap: 4px; }
  .files li { display: flex; justify-content: space-between; gap: 12px; flex-wrap: wrap; }
  .bad { color: var(--danger); }
  .ready { color: var(--ok, #16a34a); font-weight: 600; }
  .stopped { margin: 0 0 6px; color: var(--text-2); }
</style>
