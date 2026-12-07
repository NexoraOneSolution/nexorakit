import './styles.css';
import { mount } from 'svelte';
import App from './App.svelte';
import MiniMonitor from './MiniMonitor.svelte';

// The same bundle serves the main window and the always-on-top mini monitor window.
// The window label is the reliable signal: in installed builds the "?view=monitor" query can be
// dropped from the app URL, which used to load the whole app into the tiny, undecorated window.
function windowLabel(): string {
  try {
    const meta = (window as unknown as { __TAURI_INTERNALS__?: { metadata?: { currentWindow?: { label?: string } } } }).__TAURI_INTERNALS__;
    return meta?.metadata?.currentWindow?.label ?? '';
  } catch {
    return '';
  }
}
const isMonitor = windowLabel() === 'monitor' || new URLSearchParams(location.search).get('view') === 'monitor';
if (isMonitor) document.documentElement.classList.add('mm-view');
mount(isMonitor ? MiniMonitor : App, { target: document.getElementById('app')! });
