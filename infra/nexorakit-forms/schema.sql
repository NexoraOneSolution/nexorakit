CREATE TABLE IF NOT EXISTS submissions (
  id TEXT PRIMARY KEY,
  created_at TEXT NOT NULL,
  name TEXT NOT NULL,
  email TEXT NOT NULL,
  phone TEXT,
  company TEXT,
  request_type TEXT NOT NULL,
  pc_count INTEGER,
  os TEXT,
  app_version TEXT,
  message TEXT NOT NULL,
  attachment_key TEXT,
  status TEXT NOT NULL DEFAULT 'new',
  ip_hash TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_submissions_created ON submissions(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_submissions_ip_created ON submissions(ip_hash, created_at);

CREATE TABLE IF NOT EXISTS shared_presets (
  code TEXT PRIMARY KEY,
  preset_json TEXT NOT NULL,
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_presets_expires ON shared_presets(expires_at);
