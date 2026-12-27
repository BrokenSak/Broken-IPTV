-- Sincronizzazione cifrata sul dispositivo e con versione.
-- Da eseguire PRIMA di pubblicare il Worker nuovo. Non tocca i dati esistenti.
--
--   npx wrangler d1 execute broken-iptv-sync --remote --file=./migrations/005_sync_cifrata.sql
CREATE TABLE IF NOT EXISTS sync_blobs (
  id         TEXT PRIMARY KEY,
  data       TEXT NOT NULL,
  version    INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);

-- I consigli per la Home, una riga per sezione, uguali per tutti.
CREATE TABLE IF NOT EXISTS discover (
  key        TEXT PRIMARY KEY,
  data       TEXT NOT NULL,
  refresh_at INTEGER NOT NULL
);
