<script lang="ts">
  import { onMount } from 'svelte';
  import { invoke } from '@tauri-apps/api/core';
  import Icon from '../components/Icon.svelte';
  import { revealPath } from '../lib/tools';
  import { inTauri, openExternal } from '../lib/tauri';
  import { toasts } from '../lib/toasts.svelte';

  interface PortInfo { port: number; name: string }
  interface Host { ip: string; mac: string | null; hostname: string | null; ports: PortInfo[]; kind: string; isGateway: boolean; isSelf: boolean; privateMac: boolean }
  interface ScanResult { range: string; scanned: number; hosts: Host[]; seconds: number }
  interface Overview { localIps: string[]; gateway: string | null; suggestedRanges: string[] }
  interface PublicInfo { ip: string; country: string; server: string }
  interface Speed { latencyMs: number; jitterMs: number; mbps: number }
  interface Lookup { host: string; addresses: string[]; ms: number }
  interface Ping { target: string; timesMs: (number | null)[] }

  let tab = $state<'scan' | 'speed' | 'tools'>('scan');

  // ---- Scanner
  let overview = $state<Overview | null>(null);
  let range = $state('');
  let scanning = $state(false);
  let result = $state<ScanResult | null>(null);
  let scanError = $state<string | null>(null);
  let filter = $state('');
  let sortBy = $state<'ip' | 'kind' | 'name'>('ip');
  let ports = $state<Record<string, PortInfo[] | 'busy' | string>>({});

  const ipNum = (ip: string) => ip.split('.').reduce((n, o) => n * 256 + Number(o), 0);
  const shown = $derived.by(() => {
    const q = filter.trim().toLowerCase();
    const list = (result?.hosts ?? []).filter((h) =>
      !q || [h.ip, h.mac ?? '', h.hostname ?? '', h.kind, ...h.ports.map((p) => p.name)].some((v) => v.toLowerCase().includes(q)));
    return [...list].sort((a, b) =>
      sortBy === 'kind' ? a.kind.localeCompare(b.kind) || ipNum(a.ip) - ipNum(b.ip)
      : sortBy === 'name' ? (a.hostname ?? '~').localeCompare(b.hostname ?? '~') || ipNum(a.ip) - ipNum(b.ip)
      : ipNum(a.ip) - ipNum(b.ip));
  });

  onMount(async () => {
    if (!inTauri) return;
    try {
      overview = await invoke<Overview>('net_overview');
      if (!range && overview.suggestedRanges.length) range = overview.suggestedRanges[0];
    } catch (e) { scanError = String(e); }
  });

  async function scan() {
    if (!inTauri) { toasts.push('warning', 'Desktop app only', 'This works inside the NexoraOne Kit desktop app.'); return; }
    scanning = true; scanError = null; ports = {};
    try {
      result = await invoke<ScanResult>('net_scan', { range });
    } catch (e) { scanError = String(e); }
    finally { scanning = false; }
  }

  async function checkPorts(ip: string) {
    ports = { ...ports, [ip]: 'busy' };
    try { ports = { ...ports, [ip]: await invoke<PortInfo[]>('net_ports', { ip }) }; }
    catch (e) { ports = { ...ports, [ip]: String(e) }; }
  }

  async function wakeMac(mac: string) {
    try { await invoke('net_wake', { mac }); toasts.push('success', 'Wake-up sent', `Sent to ${mac}. The PC needs Wake-on-LAN switched on in its BIOS and network adapter.`); }
    catch (e) { toasts.push('error', 'Could not send wake-up', String(e)); }
  }

  function copy(text: string) {
    navigator.clipboard?.writeText(text).then(() => toasts.push('success', 'Copied', text), () => {});
  }

  const csvCell = (v: string) => (/[",\n]/.test(v) || /^[=+\-@]/.test(v) ? `"${(/^[=+\-@]/.test(v) ? "'" : '') + v.replace(/"/g, '""')}"` : v);
  async function exportCsv() {
    if (!result) return;
    const rows = [['IP', 'Name', 'MAC', 'Private MAC', 'Type', 'Open services'],
      ...shown.map((h) => [h.ip, h.hostname ?? '', h.mac ?? '', h.privateMac ? 'yes' : '', h.kind, h.ports.map((p) => `${p.port} ${p.name}`).join('; ')])];
    const d = new Date();
    const pad = (n: number) => String(n).padStart(2, '0');
    const name = `scan-${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}-${pad(d.getHours())}${pad(d.getMinutes())}${pad(d.getSeconds())}.csv`;
    try {
      const path = await invoke<string>('net_save_report', { name, text: rows.map((r) => r.map(csvCell).join(',')).join('\r\n') + '\r\n' });
      toasts.push('success', 'Scan saved', path);
      await revealPath(path);
    } catch (e) { toasts.push('error', 'Could not save the scan', String(e)); }
  }

  // ---- Speed test
  let pub = $state<PublicInfo | null>(null);
  let phase = $state<'idle' | 'latency' | 'download' | 'upload' | 'done'>('idle');
  let ping = $state<Speed | null>(null);
  let down = $state<number | null>(null);
  let up = $state<number | null>(null);
  let speedError = $state<string | null>(null);

  async function speedTest() {
    if (!inTauri) { toasts.push('warning', 'Desktop app only', 'This works inside the NexoraOne Kit desktop app.'); return; }
    speedError = null; ping = null; down = null; up = null;
    try {
      phase = 'latency';
      invoke<PublicInfo>('net_public').then((p) => (pub = p), () => {});
      ping = await invoke<Speed>('net_speed', { phase: 'latency' });
      phase = 'download';
      down = (await invoke<Speed>('net_speed', { phase: 'download' })).mbps;
      phase = 'upload';
      up = (await invoke<Speed>('net_speed', { phase: 'upload' })).mbps;
      phase = 'done';
    } catch (e) { speedError = String(e); phase = 'idle'; }
  }
  const fmt = (n: number | null | undefined, d = 1) => (n == null ? '–' : n >= 100 ? n.toFixed(0) : n.toFixed(d));
  const testing = $derived(phase !== 'idle' && phase !== 'done');

  // ---- Tools
  let lookHost = $state('');
  let look = $state<Lookup | string | null>(null);
  let pingHost = $state('1.1.1.1');
  let pingPort = $state(443);
  let pingRes = $state<Ping | string | null>(null);
  let wakeInput = $state('');
  let portIp = $state('');
  let busyTool = $state<string | null>(null);

  async function doLookup() {
    busyTool = 'lookup';
    try { look = await invoke<Lookup>('net_lookup', { host: lookHost }); } catch (e) { look = String(e); } finally { busyTool = null; }
  }
  async function doPing() {
    busyTool = 'ping';
    try { pingRes = await invoke<Ping>('net_ping', { host: pingHost, port: Number(pingPort) || 443 }); } catch (e) { pingRes = String(e); } finally { busyTool = null; }
  }
  async function doPorts() {
    busyTool = 'ports';
    await checkPorts(portIp.trim());
    busyTool = null;
  }
  const pingStats = (p: Ping) => {
    const ok = p.timesMs.filter((t): t is number => t != null);
    return { ok: ok.length, min: ok.length ? Math.min(...ok) : null, avg: ok.length ? ok.reduce((a, b) => a + b, 0) / ok.length : null, max: ok.length ? Math.max(...ok) : null };
  };
</script>

<div class="page">
  <header class="ph">
    <div>
      <h1>Network tools</h1>
      <p class="muted">Find every device on your network, test your internet speed and troubleshoot connections.</p>
    </div>
  </header>

  <div class="tabs" role="tablist">
    <button role="tab" aria-selected={tab === 'scan'} class:on={tab === 'scan'} onclick={() => (tab = 'scan')}><Icon name="search" size={15} /> IP scanner</button>
    <button role="tab" aria-selected={tab === 'speed'} class:on={tab === 'speed'} onclick={() => (tab = 'speed')}><Icon name="rocket" size={15} /> Speed test</button>
    <button role="tab" aria-selected={tab === 'tools'} class:on={tab === 'tools'} onclick={() => (tab = 'tools')}><Icon name="tool" size={15} /> Tools</button>
  </div>

  {#if tab === 'scan'}
    <section class="card">
      <div class="row">
        <label class="grow field">
          <span class="muted small">Range to scan</span>
          <input bind:value={range} placeholder="192.168.1.0/24 or 192.168.1.10-200" onkeydown={(e) => e.key === 'Enter' && !scanning && scan()} />
        </label>
        <button class="btn primary" disabled={scanning || !range.trim()} onclick={scan}>
          {#if scanning}<span class="spinner sm"></span> Scanning...{:else}<Icon name="search" size={15} /> Scan{/if}
        </button>
      </div>
      {#if overview}
        <p class="muted small info">
          This PC: {overview.localIps.join(', ') || 'not on a local network'}{#if overview.gateway} · Router: {overview.gateway}{/if}
          {#if overview.suggestedRanges.length > 1}
            · Other networks:
            {#each overview.suggestedRanges as r (r)}<button class="link" onclick={() => (range = r)}>{r}</button>{' '}{/each}
          {/if}
        </p>
      {/if}
      <p class="muted small info">Only local addresses can be scanned (up to 1024 at a time). Scan only networks you own or manage.</p>
      {#if scanError}<p class="bad small">{scanError}</p>{/if}
    </section>

    {#if result}
      <section class="card">
        <div class="row">
          <div class="grow">
            <h3>{result.hosts.length} {result.hosts.length === 1 ? 'device' : 'devices'} found</h3>
            <p class="muted small">{result.scanned} addresses in {result.range} checked in {result.seconds.toFixed(1)} s.</p>
          </div>
          <input class="filter" bind:value={filter} placeholder="Filter by IP, name, MAC, type..." />
          <select bind:value={sortBy} aria-label="Sort by">
            <option value="ip">Sort: IP</option>
            <option value="kind">Sort: type</option>
            <option value="name">Sort: name</option>
          </select>
          <button class="btn" disabled={!shown.length} onclick={exportCsv}><Icon name="file" size={15} /> Export CSV</button>
        </div>
        <div class="tablewrap">
          <table>
            <thead><tr><th>IP address</th><th>Name</th><th>MAC address</th><th>Type</th><th>Open services</th><th></th></tr></thead>
            <tbody>
              {#each shown as h (h.ip)}
                {@const pr = ports[h.ip]}
                <tr class:me={h.isSelf} class:gw={h.isGateway}>
                  <td class="mono"><button class="link" title="Copy" onclick={() => copy(h.ip)}>{h.ip}</button></td>
                  <td>{h.hostname ?? ''}</td>
                  <td class="mono">{h.mac ?? ''}{#if h.privateMac} <span class="tag" title="Random MAC address used for privacy by phones and laptops">private</span>{/if}</td>
                  <td>{h.kind}</td>
                  <td class="svc">
                    {#each h.ports as p (p.port)}
                      {#if p.port === 80 || p.port === 8080 || p.port === 443 || p.port === 8443}
                        <button class="chip web" title="Open the device's web page" onclick={() => openExternal(`${p.port === 443 || p.port === 8443 ? 'https' : 'http'}://${h.ip}:${p.port}/`)}>{p.name}</button>
                      {:else}<span class="chip" title="Port {p.port}">{p.name}</span>{/if}
                    {/each}
                    {#if Array.isArray(pr)}
                      {#each pr.filter((x) => !h.ports.some((p) => p.port === x.port)) as p (p.port)}<span class="chip extra" title="Port {p.port}">{p.name}</span>{/each}
                      {#if pr.length === 0}<span class="muted small">no common ports open</span>{/if}
                    {:else if typeof pr === 'string' && pr !== 'busy'}<span class="bad small">{pr}</span>{/if}
                  </td>
                  <td class="acts">
                    <button class="btn ghost sm" disabled={pr === 'busy'} onclick={() => checkPorts(h.ip)}>{pr === 'busy' ? 'Checking...' : 'Ports'}</button>
                    {#if h.mac && !h.isSelf}<button class="btn ghost sm" title="Wake-on-LAN" onclick={() => wakeMac(h.mac!)}>Wake</button>{/if}
                  </td>
                </tr>
              {/each}
            </tbody>
          </table>
        </div>
        <p class="muted small info">Devices with a firewall can stay hidden until they talk on the network. Phones on Wi-Fi often show a private MAC instead of their real one.</p>
      </section>
    {/if}
  {:else if tab === 'speed'}
    <section class="card speed">
      <div class="gauges">
        <div class="g"><span class="muted small">Ping</span><b>{fmt(ping?.latencyMs, 0)}</b><span class="muted small">ms{#if ping} · jitter {fmt(ping.jitterMs)} ms{/if}</span>{#if phase === 'latency'}<span class="spinner sm"></span>{/if}</div>
        <div class="g"><span class="muted small">Download</span><b>{fmt(down)}</b><span class="muted small">Mbps</span>{#if phase === 'download'}<span class="spinner sm"></span>{/if}</div>
        <div class="g"><span class="muted small">Upload</span><b>{fmt(up)}</b><span class="muted small">Mbps</span>{#if phase === 'upload'}<span class="spinner sm"></span>{/if}</div>
      </div>
      <div class="row center">
        <button class="btn primary" disabled={testing} onclick={speedTest}>
          {#if testing}<span class="spinner sm"></span> Testing {phase}...{:else}<Icon name="rocket" size={15} /> {phase === 'done' ? 'Test again' : 'Start speed test'}{/if}
        </button>
      </div>
      {#if pub}<p class="muted small center-text">Public IP {pub.ip}{#if pub.country} · {pub.country}{/if}{#if pub.server} · test server {pub.server}{/if}</p>{/if}
      {#if speedError}<p class="bad small center-text">{speedError}</p>{/if}
      <p class="muted small center-text">Uses Cloudflare's public speed-test service and about 100-250 MB of data on fast lines. Close downloads and streaming for a fair result.</p>
    </section>
  {:else}
    <div class="toolgrid">
      <section class="card">
        <h3><Icon name="globe" size={16} /> DNS lookup</h3>
        <div class="row"><input class="grow" bind:value={lookHost} placeholder="example.com" onkeydown={(e) => e.key === 'Enter' && doLookup()} />
          <button class="btn" disabled={busyTool === 'lookup' || !lookHost.trim()} onclick={doLookup}>Look up</button></div>
        {#if typeof look === 'string'}<p class="bad small">{look}</p>
        {:else if look}<p class="small">{look.addresses.join(', ') || 'No addresses'} <span class="muted">({look.ms.toFixed(0)} ms)</span></p>{/if}
      </section>

      <section class="card">
        <h3><Icon name="refresh" size={16} /> Ping (TCP)</h3>
        <div class="row"><input class="grow" bind:value={pingHost} placeholder="1.1.1.1 or example.com" />
          <input class="port" type="number" min="1" max="65535" bind:value={pingPort} aria-label="Port" />
          <button class="btn" disabled={busyTool === 'ping' || !pingHost.trim()} onclick={doPing}>Ping</button></div>
        {#if typeof pingRes === 'string'}<p class="bad small">{pingRes}</p>
        {:else if pingRes}
          {@const s = pingStats(pingRes)}
          <p class="small">{pingRes.target}: {s.ok}/{pingRes.timesMs.length} replies{#if s.ok} · min {fmt(s.min)} / avg {fmt(s.avg)} / max {fmt(s.max)} ms{/if}</p>
        {/if}
        <p class="muted small">Connects to the port instead of ICMP, so it also works where ping is blocked.</p>
      </section>

      <section class="card">
        <h3><Icon name="lock" size={16} /> Port check</h3>
        <div class="row"><input class="grow" bind:value={portIp} placeholder="192.168.1.20" onkeydown={(e) => e.key === 'Enter' && doPorts()} />
          <button class="btn" disabled={busyTool === 'ports' || !portIp.trim()} onclick={doPorts}>Check</button></div>
        {#if portIp.trim() && ports[portIp.trim()] && ports[portIp.trim()] !== 'busy'}
          {@const pr = ports[portIp.trim()]}
          {#if typeof pr === 'string'}<p class="bad small">{pr}</p>
          {:else if pr.length === 0}<p class="small">No common ports open.</p>
          {:else}<p class="svc">{#each pr as p (p.port)}<span class="chip">{p.port} · {p.name}</span>{/each}</p>{/if}
        {/if}
        <p class="muted small">Local network devices only. Checks about 50 common services.</p>
      </section>

      <section class="card">
        <h3><Icon name="monitor" size={16} /> Wake-on-LAN</h3>
        <div class="row"><input class="grow" bind:value={wakeInput} placeholder="AA:BB:CC:DD:EE:FF" />
          <button class="btn" disabled={!wakeInput.trim()} onclick={() => wakeMac(wakeInput.trim())}>Wake</button></div>
        <p class="muted small">Switches on a PC on this network. Wake-on-LAN must be on in its BIOS and network adapter settings.</p>
      </section>
    </div>
  {/if}
</div>

<style>
  .tabs { display: inline-flex; gap: 2px; padding: 3px; border-radius: var(--r-md); background: var(--surface-2); margin-bottom: 14px; }
  .tabs button { display: inline-flex; align-items: center; gap: 6px; height: 34px; padding: 0 14px; border: 0; border-radius: calc(var(--r-md) - 3px); background: none; color: var(--text-2); font: inherit; font-size: 13px; cursor: pointer; }
  .tabs button.on { background: var(--surface); color: var(--text); font-weight: 600; box-shadow: var(--shadow-sm); }
  h3 { display: flex; align-items: center; gap: 8px; margin: 0 0 8px; font-size: 15px; }
  .row { display: flex; align-items: flex-end; gap: 10px; flex-wrap: wrap; }
  .row.center { justify-content: center; }
  .grow { flex: 1; min-width: 180px; }
  .field { display: grid; gap: 4px; }
  input, select { height: 36px; padding: 0 10px; border-radius: var(--r-md); border: 1px solid var(--border); background: var(--surface); color: var(--text); font: inherit; font-size: 13px; }
  input:focus, select:focus { outline: none; border-color: var(--accent); box-shadow: 0 0 0 3px var(--ring); }
  .filter { width: 220px; }
  .port { width: 86px; }
  .info { margin: 8px 0 0; line-height: 1.45; }
  .bad { color: var(--danger); white-space: pre-wrap; }
  .link { border: 0; background: none; padding: 0; color: var(--accent); font: inherit; cursor: pointer; }
  .tablewrap { overflow-x: auto; margin-top: 12px; }
  table { width: 100%; border-collapse: collapse; font-size: 13px; }
  th { text-align: left; font-weight: 600; color: var(--muted); font-size: 12px; padding: 6px 8px; border-bottom: 1px solid var(--border); white-space: nowrap; }
  td { padding: 7px 8px; border-bottom: 1px solid var(--border); vertical-align: top; }
  tr.me td { background: color-mix(in srgb, var(--accent) 6%, transparent); }
  tr.gw td { background: color-mix(in srgb, var(--success) 7%, transparent); }
  .mono { font-family: var(--mono); font-size: 12px; white-space: nowrap; }
  .tag { font-family: var(--font); font-size: 10.5px; padding: 1px 6px; border-radius: 999px; background: var(--surface-2); color: var(--text-2); }
  .svc { display: flex; flex-wrap: wrap; gap: 4px; }
  .chip { font-size: 11.5px; padding: 2px 8px; border-radius: 999px; background: var(--surface-2); color: var(--text-2); text-decoration: none; white-space: nowrap; }
  .chip.web { border: 0; font: inherit; font-size: 11.5px; color: var(--accent); cursor: pointer; }
  .chip.extra { border: 1px dashed var(--border-strong); }
  .acts { white-space: nowrap; text-align: right; }
  .speed { padding: 28px 18px; }
  .gauges { display: grid; grid-template-columns: repeat(3, 1fr); gap: 14px; margin-bottom: 22px; }
  .g { display: flex; flex-direction: column; align-items: center; gap: 4px; padding: 18px 10px; border-radius: var(--r-lg); background: var(--surface-2); }
  .g b { font-size: 40px; letter-spacing: -0.03em; line-height: 1.1; font-variant-numeric: tabular-nums; }
  .center-text { text-align: center; margin: 10px 0 0; }
  .toolgrid { display: grid; grid-template-columns: repeat(auto-fill, minmax(360px, 1fr)); gap: 12px; }
  .toolgrid .card { margin: 0; }
  .toolgrid p { margin: 8px 0 0; }
</style>
