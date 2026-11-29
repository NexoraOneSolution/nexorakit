import { defineConfig, type Plugin } from 'vite';
import { svelte } from '@sveltejs/vite-plugin-svelte';
import { readFileSync, readdirSync } from 'node:fs';
import { resolve } from 'node:path';

const catalogDir = resolve(__dirname, '../../catalog');

/** Browser preview only (`npm run dev` outside Tauri): serve the repo catalog. */
function devCatalog(): Plugin {
  return {
    name: 'nexorakit-dev-catalog',
    apply: 'serve',
    configureServer(server) {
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
    }
  };
}

export default defineConfig({
  plugins: [svelte(), devCatalog()],
  clearScreen: false,
  server: { port: 5173, strictPort: true },
  build: { target: 'es2021', minify: 'esbuild', sourcemap: false, chunkSizeWarningLimit: 600 }
});
