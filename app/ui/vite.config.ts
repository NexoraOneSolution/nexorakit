import { defineConfig, type Plugin } from 'vite';
import { svelte } from '@sveltejs/vite-plugin-svelte';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { extname, resolve } from 'node:path';
import { spawn } from 'node:child_process';

const catalogDir = resolve(__dirname, '../../catalog');
const catalogIconDir = resolve(catalogDir, 'icons');

/** Browser preview only (`npm run dev` outside Tauri): serve the repo catalog. */
function devCatalog(): Plugin {
  return {
    name: 'nexorakit-dev-catalog',
    apply: 'serve',
    configureServer(server) {
      server.middlewares.use('/__catalog/icons', (req, res) => {
        const fileName = (req.url ?? '').split('?')[0].replace(/^\/+/, '');
        if (!/^[a-z0-9._-]+\.(png|svg)$/i.test(fileName)) {
          res.statusCode = 404;
          res.end();
          return;
        }
        const filePath = resolve(catalogIconDir, fileName);
        if (!existsSync(filePath)) {
          res.statusCode = 404;
          res.end();
          return;
        }
        res.setHeader('Content-Type', extname(fileName).toLowerCase() === '.svg' ? 'image/svg+xml' : 'image/png');
        res.end(readFileSync(filePath));
      });

      server.middlewares.use('/__catalog', (req, res) => {
        const strip = (s: string) => s.replace(/^﻿/, '');
        let body = '[]';
        if (req.url === '/apps.json') body = strip(readFileSync(resolve(catalogDir, 'apps.json'), 'utf8'));
        else if (req.url === '/presets.json') {
          const dir = resolve(catalogDir, 'presets');
          body = JSON.stringify(readdirSync(dir).filter((f) => f.endsWith('.json')).sort().map((f) => JSON.parse(strip(readFileSync(resolve(dir, f), 'utf8')))));
        }
        res.setHeader('Content-Type', 'application/json');
        res.end(body);
      });

      // Dev-only: run read-only bridge queries for real so the browser preview shows real data.
      const queries = new Set(['health.overview', 'tweaks.list', 'bloat.list', 'startup.list', 'license.status', 'usb.list', 'journal.list', 'power.current', 'drivers.list', 'drivers.problems', 'printers.list', 'isos.list', 'system.inventory']);
      server.middlewares.use('/__tool', (req, res) => {
        const tool = decodeURIComponent((req.url ?? '').replace(/^\//, ''));
        res.setHeader('Content-Type', 'application/json');
        if (process.platform !== 'win32' || !queries.has(tool)) { res.statusCode = 404; res.end('{"error":"not available"}'); return; }
        if (tool === 'system.inventory' && process.env.NEXORAKIT_DEMO === '1') {
          res.end(JSON.stringify({
            generatedAt: new Date().toISOString(),
            sections: {
              operatingSystem: { status: 'available', message: '', items: [{ label: 'Edition', value: 'Windows 11 Pro' }, { label: 'Version', value: '10.0' }, { label: 'Build', value: '26100' }, { label: 'Architecture', value: '64-bit' }, { label: 'Uptime', value: '3 days, 6 hours' }] },
              processor: { status: 'available', message: '', items: [{ model: 'Example 8-Core Processor', cores: 8, logicalProcessors: 16, virtualizationCapability: 'Supported', virtualizationFirmware: 'Enabled' }] },
              memory: { status: 'available', message: '', items: [{ totalGb: 32, populatedModules: [{ capacityGb: 16, speedMhz: 5600, formFactor: 12 }, { capacityGb: 16, speedMhz: 5600, formFactor: 12 }] }] },
              graphics: { status: 'available', message: '', items: [{ model: 'Example Graphics Adapter', driverVersion: '32.0.1', adapterMemoryGb: 8 }] },
              storage: { status: 'available', message: '', items: [{ disks: [{ model: 'Example NVMe SSD', sizeGb: 953.9, interface: 'SCSI', mediaType: 'Fixed hard disk media' }], volumes: [{ drive: 'C:', fileSystem: 'NTFS', sizeGb: 953.9, freeGb: 412.6 }] }] },
              network: { status: 'available', message: '', items: [{ name: 'Example Ethernet Adapter', link: 'Connected', speedMbps: 1000 }] },
              firmware: { status: 'available', message: '', items: [{ label: 'System manufacturer', value: 'Example Systems' }, { label: 'System model', value: 'Example Desktop' }, { label: 'Motherboard', value: 'Example Board' }, { label: 'Firmware version', value: '1.0' }, { label: 'Boot mode', value: 'UEFI' }] },
              powerAndBattery: { status: 'available', message: '', items: [{ label: 'Active power plan', value: 'Balanced' }] },
              driverHealth: { status: 'available', message: '', items: [{ label: 'Problem devices', value: 'Windows reports no devices with a configuration error.' }] }
            },
            privacy: { localOnly: true, excluded: ['usernames', 'serial numbers', 'product keys', 'IP and MAC addresses', 'full device identifiers', 'user file paths', 'process command lines'] }
          }));
          return;
        }
        const bridge = resolve(__dirname, '../../src/AppBridge.ps1');
        const p = spawn('powershell.exe', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', bridge, '-Tool', tool]);
        let out = '';
        p.stdout.on('data', (d) => (out += d));
        p.on('close', () => {
          const ev = out.split(/\r?\n/).filter((l) => l.startsWith('{')).map((l) => JSON.parse(l)).find((e) => e.type === 'data' || e.type === 'error');
          if (!ev || ev.type === 'error') { res.statusCode = 500; res.end(JSON.stringify({ error: ev?.message ?? 'no data' })); return; }
          res.end(JSON.stringify(ev.data ?? null));
        });
        p.stdin.end('{}');
      });
    }
  };
}

function bundleCatalogIcons(): Plugin {
  return {
    name: 'nexorakit-bundled-catalog-icons',
    apply: 'build',
    buildStart() {
      for (const fileName of readdirSync(catalogIconDir).filter((file) => /\.(png|svg)$/i.test(file))) {
        this.emitFile({
          type: 'asset',
          fileName: `catalog/icons/${fileName}`,
          source: readFileSync(resolve(catalogIconDir, fileName))
        });
      }
    }
  };
}

export default defineConfig({
  plugins: [svelte(), bundleCatalogIcons(), devCatalog()],
  clearScreen: false,
  server: { port: 5173, strictPort: true },
  build: { target: 'es2021', minify: 'esbuild', sourcemap: false, chunkSizeWarningLimit: 600 }
});
