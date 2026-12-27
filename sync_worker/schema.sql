-- Schema completo, per un database nuovo. Su quello già in produzione si
-- applicano le migrazioni in `migrations/`.

-- Un blob per codice di sincronizzazione. `id` è derivato dal codice sul
-- dispositivo, `data` è cifrato (AES-GCM) con una chiave che qui non arriva
-- mai. `version` cresce a ogni scrittura: è ciò che impedisce a due dispositivi
-- di sovrascriversi a vicenda.
CREATE TABLE IF NOT EXISTS sync_blobs (
  id         TEXT PRIMARY KEY,
  data       TEXT NOT NULL,
  version    INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);

-- Il formato precedente, non cifrato. Resta solo per travasare i dati di chi
-- sincronizzava già: nessuna riga nuova viene più creata.
CREATE TABLE IF NOT EXISTS blobs (
  id         TEXT PRIMARY KEY,
  data       TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);

-- I consigli per la Home, una riga per sezione, uguali per tutti.
CREATE TABLE IF NOT EXISTS discover (
  key        TEXT PRIMARY KEY,
  data       TEXT NOT NULL,
  refresh_at INTEGER NOT NULL
);
