-- Cancella ciò che serviva al pannello: utenze, dispositivi e playlist cifrate.
--
-- ⚠️ NON si torna indietro. Da eseguire solo quando il Worker nuovo è online e
-- tutti i dispositivi hanno già la loro playlist (chi l'aveva ricevuta dal
-- pannello la conserva: è salvata nell'app).
--
--   npx wrangler d1 execute broken-iptv-sync --remote --file=./migrations/006_via_il_pannello.sql
DROP TABLE IF EXISTS profiles;
DROP TABLE IF EXISTS accounts;
DROP TABLE IF EXISTS codes;
