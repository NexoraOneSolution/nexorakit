export interface CatalogApp {
  id: string;
  name: string;
  category: string;
  description?: string;
  icon?: string;
  os?: string[];
  publisher?: string;
  homepage?: string;
  officialDomain?: string;
  license?: string;
  redistributable?: boolean;
  winget?: string;
  choco?: string;
  direct?: {
    url: string;
    sha256?: string | null;
    silentArgs?: string;
  };
  githubRelease?: {
    repo: string;
    asset: string;
    assetArm64?: string;
    sums?: string;
    silentArgs?: string;
    displayName?: string;
  };
  brew?: string;
  flatpak?: string;
  apt?: string;
  dnf?: string;
  pacman?: string;
}

export interface Preset {
  id: string;
  name: string;
  description?: string;
  apps: string[];
}

export interface Catalog {
  apps: CatalogApp[];
  presets: Preset[];
}

export interface PlatformInfo {
  os: string; // windows | linux | macos
  arch: string;
  version: string;
}

export interface EngineEvent {
  type: string;
  step: string;
  appId: string;
  status: string;
  progress: number;
  message: string;
  data?: { path?: string | null } & Record<string, unknown>;
}

export interface TweakItem {
  id: string;
  name: string;
  description?: string;
  applied: boolean;
}

export type PageId =
  | 'home' | 'dashboard' | 'install' | 'updates' | 'health' | 'debloat' | 'performance'
  | 'maintenance' | 'backup' | 'drivers' | 'system' | 'usb' | 'licensing' | 'settings' | 'about' | 'addons' | 'network';

export type ItemState = 'queued' | 'working' | 'done' | 'skipped' | 'failed';

export interface PaletteCommand {
  id: string;
  label: string;
  hint?: string;
  icon: string;
  run: () => void;
}

