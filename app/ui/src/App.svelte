<script lang="ts">
  import { onMount } from 'svelte';
  import { invoke } from '@tauri-apps/api/core';
  import { listen } from '@tauri-apps/api/event';

  interface EngineEvent {
    type: string;
    step: string;
    appId: string;
    status: string;
    progress: number;
    message: string;
  }

  const allPages = [
    { id: 'home', label: 'Home', os: ['windows', 'linux', 'macos'] },
    { id: 'install', label: 'Install Apps', os: ['windows', 'linux', 'macos'] },
    { id: 'update', label: 'Update Apps', os: ['windows', 'linux', 'macos'] },
    { id: 'debloat', label: 'Debloat', os: ['windows'] },
    { id: 'privacy', label: 'Privacy', os: ['windows'] },
    { id: 'cleanup', label: 'Cleanup', os: ['windows', 'linux', 'macos'] },
    { id: 'repair', label: 'Repair', os: ['windows'] },
    { id: 'performance', label: 'Performance', os: ['windows'] },
    { id: 'drivers', label: 'Drivers', os: ['windows'] },
    { id: 'backup', label: 'Backup & Migration', os: ['windows'] },
    { id: 'wifi', label: 'Wi-Fi Backup', os: ['windows'] },
    { id: 'usb', label: 'USB Maker', os: ['windows'] },
    { id: 'report', label: 'System Report', os: ['windows'] },
    { id: 'licensing', label: 'Licensing', os: ['windows'] },
    { id: 'settings', label: 'Settings', os: ['windows', 'linux', 'macos'] },
    { id: 'about', label: 'About / Contact', os: ['windows', 'linux', 'macos'] }
  ];

  let osName = $state('windows');
  let arch = $state('x86_64');
  let activePage = $state('home');
  let lightTheme = $state(false);
  let progress = $state(0);
  let statusText = $state('Ready');
  let logs = $state<string[]>(['NexoraKit Tauri 2 Desktop initialized.']);
  let paletteOpen = $state(false);
  let paletteQuery = $state('');

  const visiblePages = $derived(allPages.filter(p => p.os.includes(osName)));

  function toggleTheme() {
    lightTheme = !lightTheme;
    document.documentElement.classList.toggle('light', lightTheme);
  }

  async function runAction(action: string, arg?: string) {
    statusText = `Running ${action}...`;
    progress = 10;
    logs = [...logs, `> Executing ${action}${arg ? ' (' + arg + ')' : ''}...`];
    try {
      await invoke('run_engine_action', { action, arg: arg ?? null });
    } catch (err) {
      logs = [...logs, `ERROR: ${String(err)}`];
      statusText = 'Ready';
    }
  }

  onMount(async () => {
    try {
      const info = await invoke<{ os: string; arch: string }>('get_platform_info');
      osName = info.os;
      arch = info.arch;
    } catch { /* Browser preview fallback */ }

    await listen<EngineEvent>('engine-event', (event) => {
      const p = event.payload;
      progress = p.progress;
      statusText = `${p.step}: ${p.status}`;
      logs = [...logs, `[${p.status}] ${p.message}`];
    });

    window.addEventListener('keydown', (e) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') {
        e.preventDefault();
        paletteOpen = !paletteOpen;
      }
    });
  });
</script>

<div class="shell">
  <header class="topbar">
    <div>
      <strong style="color:var(--accent); font-size:17px;">NexoraKit</strong>
      <span style="color:var(--muted); font-size:12px; margin-left:8px;">v1.0.0 | {osName} ({arch}) | NexoraOne Solution</span>
    </div>
    <div style="display:flex; gap:8px;">
      <button class="btn secondary" onclick={() => (paletteOpen = true)}>Ctrl+K Search</button>
      <button class="btn secondary" onclick={toggleTheme}>{lightTheme ? 'Dark' : 'Light'} Theme</button>
    </div>
  </header>

  <aside class="sidebar">
    {#each visiblePages as page}
      <button class="nav-btn {activePage === page.id ? 'active' : ''}" onclick={() => (activePage = page.id)}>
        {page.label}
      </button>
    {/each}
  </aside>

  <main class="main">
    {#if activePage === 'home'}
      <h2>System Overview</h2>
      <div class="card">
        <p>Platform: <strong>{osName}</strong> ({arch})</p>
        <p style="color:var(--muted);">One command. Every app. Clean PC. Official vendor sources only.</p>
      </div>
      <div style="display:flex; gap:10px; flex-wrap:wrap;">
        <button class="btn" onclick={() => runAction('detect')}>Detect System</button>
        <button class="btn secondary" onclick={() => runAction('install-preset', 'office')}>Install Office Preset</button>
        <button class="btn secondary" onclick={() => runAction('cleanup')}>Quick Cleanup</button>
        <button class="btn secondary" onclick={() => runAction('report')}>Export HTML Report</button>
      </div>
    {:else if activePage === 'install'}
      <h2>Install Applications</h2>
      <div style="display:flex; gap:10px; flex-wrap:wrap;">
        <button class="btn" onclick={() => runAction('install-preset', 'basic')}>Basic PC</button>
        <button class="btn" onclick={() => runAction('install-preset', 'office')}>Office PC</button>
        <button class="btn" onclick={() => runAction('install-preset', 'developer')}>Developer</button>
        <button class="btn" onclick={() => runAction('install-preset', 'gamer')}>Gamer</button>
        <button class="btn" onclick={() => runAction('install-preset', 'it-technician')}>IT Technician</button>
        <button class="btn" onclick={() => runAction('install-preset', 'student')}>Student</button>
      </div>
    {:else if activePage === 'update'}
      <h2>Update All Installed Apps</h2>
      <button class="btn" onclick={() => runAction('update-all')}>Update All Apps Now</button>
    {:else if activePage === 'cleanup'}
      <h2>System Cleanup</h2>
      <button class="btn" onclick={() => runAction('cleanup')}>Run System Cleanup</button>
    {:else if activePage === 'report'}
      <h2>System Report</h2>
      <button class="btn" onclick={() => runAction('report')}>Generate Branded HTML Report</button>
    {:else if activePage === 'about'}
      <h2>About NexoraKit</h2>
      <div class="card">
        <p><strong>NexoraKit</strong> by NexoraOne Solution — MIT License.</p>
        <p style="color:var(--muted);">Official sources only. Zero telemetry by default.</p>
        <a class="btn" href="https://nexorakit.nexoraonesolution.com/contact" target="_blank">Contact / Report a Problem</a>
      </div>
    {:else}
      <h2>{visiblePages.find(p => p.id === activePage)?.label}</h2>
      <div class="card">
        <p style="color:var(--muted);">Powered by the NexoraKit engine ({osName}). Use the PowerShell/sh engine commands or quick actions on Home.</p>
      </div>
    {/if}

    {#if paletteOpen}
      <div class="card" style="position:fixed; top:70px; left:50%; transform:translateX(-50%); width:420px; z-index:99;">
        <input bind:value={paletteQuery} placeholder="Jump to page..." style="width:100%; padding:8px; margin-bottom:8px;" />
        {#each visiblePages.filter(p => p.label.toLowerCase().includes(paletteQuery.toLowerCase())) as p}
          <button class="nav-btn" onclick={() => { activePage = p.id; paletteOpen = false; }}>{p.label}</button>
        {/each}
        <button class="btn secondary" onclick={() => (paletteOpen = false)}>Close</button>
      </div>
    {/if}
  </main>

  <footer class="logbar">
    <div style="display:flex; justify-content:space-between; align-items:center; font-size:12px;">
      <span style="color:var(--muted);">{statusText}</span>
      <progress value={progress} max="100" style="width:220px;"></progress>
    </div>
    <div class="logbox">
      {#each logs as line}
        <div>{line}</div>
      {/each}
    </div>
  </footer>
</div>
