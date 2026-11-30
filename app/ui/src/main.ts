import './styles.css';
import { mount } from 'svelte';
import App from './App.svelte';
import MiniMonitor from './MiniMonitor.svelte';

// The same bundle serves the main window and the always-on-top mini monitor window.
const isMonitor = new URLSearchParams(location.search).get('view') === 'monitor';
if (isMonitor) document.documentElement.classList.add('mm-view');
mount(isMonitor ? MiniMonitor : App, { target: document.getElementById('app')! });
