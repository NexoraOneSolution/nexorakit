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
      const queries = new Set(['health.overview', 'tweaks.list', 'bloat.list', 'startup.list', 'license.status', 'usb.list', 'journal.list', 'power.current', 'drivers.list', 'drivers.problems', 'printers.list', 'isos.list']);
      server.middlewares.use('/__tool', (req, res) => {
        const tool = decodeURIComponent((req.url ?? '').replace(/^\//, ''));
        res.setHeader('Content-Type', 'application/json');
        if (process.platform !== 'win32' || !queries.has(tool)) { res.statusCode = 404; res.end('{"error":"not available"}'); return; }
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
