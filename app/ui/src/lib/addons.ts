import type { PageId } from './types';

/** Optional features the user can install from the Add-ons page. They ship inside the signed app,
 *  so installing only switches them on: nothing extra is downloaded or run. */
export interface Addon {
  id: string;
  name: string;
  icon: string;
  page: PageId;
  summary: string;
  features: string[];
  /** Does the add-on contact anything outside this PC and its local network? */
  internet?: string;
}

export const ADDONS: Addon[] = [
  {
    id: 'network',
    name: 'Network tools',
    icon: 'globe',
    page: 'network',
    summary: 'An advanced IP scanner for your local network, an internet speed test and everyday network tools for technicians.',
    features: [
      'IP scanner: every device on the network with name, MAC address, open services and device type',
      'Spot routers, printers, cameras, phones (private MAC), PCs and servers at a glance',
      'Port check of a single device (about 50 common services)',
      'Wake-on-LAN to switch PCs on from the list',
      'Internet speed test: ping, jitter, download and upload',
      'Public IP, DNS lookup and ping with timings',
      'Export scans to CSV'
    ],
    internet: 'The speed test and public-IP check use Cloudflare\'s public speed-test service (speed.cloudflare.com). Scans stay on your local network.'
  }
];
