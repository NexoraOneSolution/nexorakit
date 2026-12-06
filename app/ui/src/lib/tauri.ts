import { invoke } from '@tauri-apps/api/core';
import type { Catalog, PlatformInfo } from './types';

/** True when running inside the Tauri shell (false in a plain browser preview). */
export const inTauri = typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window;

export async function getPlatformInfo(): Promise<PlatformInfo> {
  if (!inTauri) {
    const ua = navigator.userAgent.toLowerCase();
    const os = ua.includes('mac') ? 'macos' : ua.includes('linux') ? 'linux' : 'windows';
    return { os, arch: 'x86_64', version: 'preview' };
  }
  return invoke<PlatformInfo>('get_platform_info');
}

export async function getCatalog(): Promise<Catalog> {
  if (!inTauri) {
    // Browser preview: the dev server serves the repo catalog (see vite.config.ts).
    const [apps, presets] = await Promise.all([
      fetch('/__catalog/apps.json').then((r) => r.json()),
      fetch('/__catalog/presets.json').then((r) => r.json())
    ]);
    return { apps, presets };
  }
  return invoke<Catalog>('get_catalog');
}

export async function openExternal(url: string): Promise<void> {
  if (!inTauri) {
    window.open(url, '_blank', 'noopener');
    return;
  }
  const { openUrl } = await import('@tauri-apps/plugin-opener');
  await openUrl(url);
}

export interface BuildStatus {
  engine: { ok: boolean; checked: number; problems: string[] };
  signature: { status: string; signer: string } | null;
  devBuild: boolean;
}

/** Checks that the app's own files are the official, unmodified build. */
export async function getBuildStatus(): Promise<BuildStatus | null> {
  if (!inTauri) return null;
  return invoke<BuildStatus>('official_build_status');
}
