// NexoraOne Solution: who makes NexoraOne Kit, and the services it offers.
// Public company contacts only (no personal addresses). Opening a link sends nothing about this PC.

export const COMPANY = {
  name: 'NexoraOne Solution',
  tagline: 'All your tech needs in one place.',
  city: 'Surat, India · serving clients worldwide',
  site: 'https://nexoraonesolution.com',
  services: 'https://nexoraonesolution.com/services',
  products: 'https://nexoraonesolution.com/products',
  email: 'info@nexoraonesolution.com',
  phone: '+91 73836 15778',
  whatsapp: 'https://wa.me/917383615778',
};

export const KIT_SITE = 'https://nexorakit.nexoraonesolution.com';
export const LEGAL = {
  terms: `${KIT_SITE}/terms.html`,
  privacy: `${KIT_SITE}/privacy.html`,
};

export interface Service { icon: string; title: string; text: string }

export const SERVICES: Service[] = [
  { icon: 'monitor', title: 'Office IT setup & support', text: 'PCs, laptops, printers, Wi-Fi, networking and CCTV, set up and looked after.' },
  { icon: 'globe', title: 'Websites & hosting', text: 'Business websites with hosting, SSL, WhatsApp leads and SEO basics.' },
  { icon: 'message', title: 'Business email', text: 'info@yourdomain mailboxes, Google Workspace and Microsoft 365.' },
  { icon: 'cpu', title: 'Cloud & servers', text: 'Managed VPS, hosting, backups and monitoring for your business.' },
  { icon: 'package', title: 'Business software', text: 'ERP, accounts, CRM, POS and HR, ready to use. Ask for a demo.' },
  { icon: 'shield', title: 'NexoraOne Kit for business', text: 'Custom presets, branded builds, remote management and support plans.' },
];
