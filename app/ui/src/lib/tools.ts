import { invoke } from '@tauri-apps/api/core';
import { inTauri } from './tauri';

/** Read-only Windows tool (see src/AppBridge.ps1). Resolves with the tool's data. */
export async function query<T>(tool: string, args: Record<string, unknown> = {}): Promise<T> {
  if (!inTauri) {
    if (import.meta.env.DEV) {
      const r = await fetch(`/__tool/${encodeURIComponent(tool)}`);
      const body = await r.json();
      if (!r.ok) throw new Error(body?.error ?? 'Preview query failed');
      return body as T;
    }
    throw new Error('Available in the NexoraOne Kit desktop app');
  }
  return invoke<T>('tool_query', { tool, args });
}

export async function pickFolder(title: string): Promise<string | null> {
  if (!inTauri) return null;
  const { open } = await import('@tauri-apps/plugin-dialog');
  const r = await open({ title, directory: true, multiple: false });
  return typeof r === 'string' ? r : null;
}

export async function pickOpenFile(title: string, name: string, extensions: string[]): Promise<string | null> {
  if (!inTauri) return null;
  const { open } = await import('@tauri-apps/plugin-dialog');
  const r = await open({ title, multiple: false, directory: false, filters: [{ name, extensions }] });
  return typeof r === 'string' ? r : null;
}

export async function pickSaveFile(title: string, defaultPath: string, name: string, extensions: string[]): Promise<string | null> {
  if (!inTauri) return null;
  const { save } = await import('@tauri-apps/plugin-dialog');
  return (await save({ title, defaultPath, filters: [{ name, extensions }] })) ?? null;
}

/** Shows a generated file in Explorer/Finder (does not run it). */
export async function revealPath(path: string): Promise<void> {
  if (!inTauri) return;
  const { revealItemInDir } = await import('@tauri-apps/plugin-opener');
  await revealItemInDir(path);
}
