CREATE TABLE IF NOT EXISTS submissions (
  id TEXT PRIMARY KEY,
  created_at TEXT NOT NULL,
  name TEXT NOT NULL,
  email TEXT NOT NULL,
  email_hash TEXT NOT NULL DEFAULT '',
  phone TEXT,
  company TEXT,
  request_type TEXT NOT NULL,
  pc_count INTEGER,
  os TEXT,
  app_version TEXT,
  message TEXT NOT NULL,
  attachment_key TEXT,
  attachment_type TEXT,
  consent_at TEXT,
  email_status TEXT NOT NULL DEFAULT 'pending',
  status TEXT NOT NULL DEFAULT 'new',
  ip_hash TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_submissions_created ON submissions(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_submissions_ip_created ON submissions(ip_hash, created_at);
CREATE INDEX IF NOT EXISTS idx_submissions_email_created ON submissions(email_hash, created_at);

CREATE TABLE IF NOT EXISTS shared_presets (
  code TEXT PRIMARY KEY,
  preset_json TEXT NOT NULL,
  ip_hash TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_presets_expires ON shared_presets(expires_at);
CREATE INDEX IF NOT EXISTS idx_presets_ip_created ON shared_presets(ip_hash, created_at);

CREATE TABLE IF NOT EXISTS ticket_counters (
  day TEXT PRIMARY KEY,
  n INTEGER NOT NULL
);
