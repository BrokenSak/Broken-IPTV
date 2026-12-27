-- Cancella i dati del vecchio formato, che contengono in chiaro gli indirizzi
-- dei film con dentro utente e password dell'abbonamento.
--
-- ⚠️ NON si torna indietro. Da eseguire quando TUTTI i dispositivi hanno l'app
-- nuova e hanno sincronizzato almeno una volta. (Svuota la tabella invece di
-- toglierla, perché il Worker la interroga ancora.)
--
--   npx wrangler d1 execute broken-iptv-sync --remote --file=./migrations/007_via_il_vecchio_formato.sql
DELETE FROM blobs;
