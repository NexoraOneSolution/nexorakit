<script lang="ts">
  import { toggleMiniMonitor } from './lib/monitor.svelte';
  import { onMount } from 'svelte';
  import Icon from './components/Icon.svelte';
  import TaskPanel from './components/TaskPanel.svelte';
  import Toasts from './components/Toasts.svelte';
  import UpdateBanner from './components/UpdateBanner.svelte';
  import CommandPalette from './components/CommandPalette.svelte';
  import Onboarding from './components/Onboarding.svelte';
  import Home from './pages/Home.svelte';
  import Install from './pages/Install.svelte';
  import Updates from './pages/Updates.svelte';
  import Maintenance from './pages/Maintenance.svelte';
  import Health from './pages/Health.svelte';
  import Debloat from './pages/Debloat.svelte';
  import Performance from './pages/Performance.svelte';
  import Backup from './pages/Backup.svelte';
  import Drivers from './pages/Drivers.svelte';
  import SystemDetails from './pages/SystemDetails.svelte';
  import Usb from './pages/Usb.svelte';
  import Licensing from './pages/Licensing.svelte';
  import Settings from './pages/Settings.svelte';
  import About from './pages/About.svelte';
  import Dashboard from './pages/Dashboard.svelte';
  import Addons from './pages/Addons.svelte';
  import Network from './pages/Network.svelte';
  import { invoke } from '@tauri-apps/api/core';
  import { inTauri } from './lib/tauri';
  import { getPlatformInfo } from './lib/tauri';
  import { catalog } from './lib/catalog.svelte';
  import { engine } from './lib/engine.svelte';
  import { updater } from './lib/updater.svelte';
  import { settings, applyTheme } from './lib/settings.svelte';
  import { toasts } from './lib/toasts.svelte';
  import type { PageId, PaletteCommand, PlatformInfo } from './lib/types';

  let platform = $state<PlatformInfo>({ os: 'windows', arch: '', version: '' });
  let page = $state<PageId>('home');
  let paletteOpen = $state(false);
  let wizardOpen = $state(false);
  let booted = $state(false);

  const versionLabel = $derived(/^\d/.test(platform.version) ? `v${platform.version}` : platform.version || '');
  const osLabel = $derived(({ windows: 'Windows', macos: 'macOS', linux: 'Linux' } as Record<string, string>)[platform.os] ?? platform.os);

  type NavItem = { id: PageId; label: string; icon: string; windowsOnly?: boolean; group?: string; addon?: string };
  const allNav: NavItem[] = [
    { id: 'home', label: 'Home', icon: 'home' },
    { id: 'dashboard', label: 'Dashboard', icon: 'monitor' },
    { id: 'install', label: 'Install apps', icon: 'download' },
    { id: 'updates', label: 'Updates', icon: 'refresh' },
    { id: 'health', label: 'PC health', icon: 'shield', windowsOnly: true, group: 'Optimize' },
    { id: 'debloat', label: 'Debloat & privacy', icon: 'sparkles', windowsOnly: true, group: 'Optimize' },
    { id: 'performance', label: 'Performance', icon: 'rocket', windowsOnly: true, group: 'Optimize' },
    { id: 'maintenance', label: 'Repair & clean', icon: 'wrench', group: 'Optimize' },
    { id: 'backup', label: 'Backup & restore', icon: 'package', windowsOnly: true, group: 'Tools' },
    { id: 'drivers', label: 'Drivers', icon: 'cpu', windowsOnly: true, group: 'Tools' },
    { id: 'system', label: 'System details', icon: 'monitor', windowsOnly: true, group: 'Tools' },
    { id: 'usb', label: 'USB maker', icon: 'download', windowsOnly: true, group: 'Tools' },
    { id: 'licensing', label: 'Licensing', icon: 'lock', windowsOnly: true, group: 'Tools' },
    { id: 'network', label: 'Network tools', icon: 'globe', group: 'Tools', addon: 'network' }
  ];
  const available = $derived(allNav.filter((n) => (!n.windowsOnly || platform.os === 'windows') && (!n.addon || settings.hasAddon(n.addon))));
  const nav = $derived(available.filter((n) => !settings.isHidden(n.id)));
  const navBottom: { id: PageId; label: string; icon: string }[] = [
    { id: 'addons', label: 'Add-ons', icon: 'package' },
    { id: 'settings', label: 'Settings', icon: 'settings' },
    { id: 'about', label: 'About', icon: 'info' }
  ];

  function installApps(ids: string[]) {
    const apps = ids.map((id) => catalog.byId(id)).filter((a) => !!a).map((a) => ({ id: a!.id, name: a!.name }));
    if (!apps.length) return;
    engine.start('install-apps', apps.map((a) => a.id).join(','), `Installing ${apps.length} ${apps.length === 1 ? 'app' : 'apps'}`, apps);
  }
  // One app at a time, so an app that is open or fails does not stop the rest (see Update-AllNexoraApps).
  const updateAll = () => engine.startTool('apps.updateAll', {}, 'Updating all apps');
  const cleanup = () => engine.start('cleanup', null, 'Freeing up space');

  const commands = $derived<PaletteCommand[]>([
    ...[...nav, ...navBottom].map((n) => ({ id: 'go:' + n.id, label: `Go to ${n.label}`, icon: n.icon, run: () => (page = n.id) })),
    { id: 'wizard', label: 'Set up this PC', icon: 'sparkles', run: () => (wizardOpen = true) },
    { id: 'update-all', label: 'Update all apps', icon: 'refresh', run: updateAll },
    { id: 'cleanup', label: 'Free up space', icon: 'trash', run: cleanup },
    { id: 'self-update', label: 'Check for NexoraOne Kit updates', icon: 'rocket', run: () => updater.check(false) },
    { id: 'mini', label: 'Show / hide mini monitor', icon: 'monitor', run: toggleMini },
    { id: 'theme', label: 'Toggle light / dark theme', icon: 'moon', run: () => (settings.theme = document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark') }
  ]);

  async function toggleMini() {
    if (!inTauri) { toasts.push('info', 'The mini monitor opens in the desktop app'); return; }
    const open = await toggleMiniMonitor();
    toasts.push('info', open ? 'Mini monitor on' : 'Mini monitor off', undefined, 1500);
  }

  function addToSelection(id: string) {
    if (!settings.selection.includes(id)) settings.selection = [...settings.selection, id];
    page = 'install';
    const app = catalog.byId(id);
    toasts.push('info', `${app?.name ?? id} added to your install list`, undefined, 2500);
  }

  function onKey(e: KeyboardEvent) {
    const mod = e.ctrlKey || e.metaKey;
    if (mod && e.key.toLowerCase() === 'k') { e.preventDefault(); paletteOpen = !paletteOpen; }
    else if (mod && e.shiftKey && e.key.toLowerCase() === 'm') { e.preventDefault(); toggleMini(); }
    else if (mod && /^[1-9]$/.test(e.key)) {
      const target = nav[Number(e.key) - 1];
      if (target) { e.preventDefault(); page = target.id; }
    }
  }

  onMount(() => {
    applyTheme(settings.theme);
    const mq = window.matchMedia('(prefers-color-scheme: dark)');
    const onScheme = () => settings.theme === 'system' && applyTheme('system');
    mq.addEventListener('change', onScheme);

    (async () => {
      platform = await getPlatformInfo().catch(() => platform);
      await Promise.all([catalog.load(platform.os), engine.init()]);
      const start = settings.startPage;
      if (available.some((n) => n.id === start) && !settings.isHidden(start)) page = start;
      booted = true;
      let showWizard = !settings.onboarded;
      if (import.meta.env.DEV) {
        // Dev-only screenshot hooks: ?page=install&theme=dark&wizard=0
        const q = new URLSearchParams(location.search);
        if (q.get('page')) page = q.get('page') as PageId;
        if (q.get('theme')) applyTheme(q.get('theme') as 'dark' | 'light');
        if (q.get('wizard') === '0') showWizard = false;
        if (q.get('pick')) settings.selection = q.get('pick')!.split(',');
      }
      if (showWizard) wizardOpen = true;
      // Quiet background check; the banner appears only if an update exists.
      if (settings.autoUpdate) setTimeout(() => updater.check(true), 2500);
    })();

    return () => mq.removeEventListener('change', onScheme);
  });
</script>

<svelte:window onkeydown={onKey} />

<div class="nk-shell" class:booted>
  <aside class="side">
    <div class="brand">
      <img src="/logo.png" alt="" width="28" height="28" />
      <div><b>NexoraOne Kit</b><span class="muted small">by NexoraOne Solution</span></div>
    </div>

    <button class="search-btn" onclick={() => (paletteOpen = true)}>
      <Icon name="search" size={15} /> <span>Search</span> <kbd>Ctrl K</kbd>
    </button>

    <nav aria-label="Main" class="mainnav">
      {#each nav as n, i (n.id)}
        {#if n.group && n.group !== nav[i - 1]?.group}<div class="navgroup muted">{n.group}</div>{/if}
        <button class="nav" class:on={page === n.id} aria-current={page === n.id ? 'page' : undefined} onclick={() => (page = n.id)}>
          <Icon name={n.icon} size={18} /> {n.label}
          {#if n.id === 'updates' && updater.phase === 'available'}<span class="pip" title="Update available"></span>{/if}
          {#if n.id === 'install' && settings.selection.length}<span class="num">{settings.selection.length}</span>{/if}
        </button>
      {/each}
    </nav>

    <div class="spacer"></div>

    <nav aria-label="More">
      {#each navBottom as n (n.id)}
        <button class="nav" class:on={page === n.id} aria-current={page === n.id ? 'page' : undefined} onclick={() => (page = n.id)}>
          <Icon name={n.icon} size={18} /> {n.label}
        </button>
      {/each}
    </nav>
    <div class="ver muted small">{versionLabel} · {osLabel}</div>
  </aside>

  <div class="main">
    <UpdateBanner />
    <main class="scroll">
      {#key page}
        <div class="pagewrap">
          {#if page === 'home'}
            <Home {platform} {osLabel} go={(p) => (page = p)} openWizard={() => (wizardOpen = true)} {updateAll} {cleanup} />
          {:else if page === 'dashboard'}
            <Dashboard os={platform.os} />
          {:else if page === 'install'}
            <Install install={installApps} />
          {:else if page === 'updates'}
            <Updates version={platform.version} {updateAll} />
          {:else if page === 'maintenance'}
            <Maintenance os={platform.os} {cleanup} />
          {:else if page === 'health'}
            <Health />
          {:else if page === 'debloat'}
            <Debloat />
          {:else if page === 'performance'}
            <Performance />
          {:else if page === 'backup'}
            <Backup />
          {:else if page === 'drivers'}
            <Drivers />
          {:else if page === 'system'}
            <SystemDetails />
          {:else if page === 'usb'}
            <Usb />
          {:else if page === 'licensing'}
            <Licensing />
          {:else if page === 'network'}
            <Network />
          {:else if page === 'addons'}
            <Addons go={(p) => (page = p)} />
          {:else if page === 'settings'}
            <Settings openWizard={() => (wizardOpen = true)} pages={available.filter((n) => n.id !== 'home')} />
          {:else}
            <About version={platform.version} {osLabel} />
          {/if}
        </div>
      {/key}
    </main>
    <TaskPanel />
  </div>
</div>

<Onboarding bind:open={wizardOpen} {osLabel} onInstall={installApps} />
<CommandPalette bind:open={paletteOpen} {commands} onInstallApp={addToSelection} />
<Toasts />
