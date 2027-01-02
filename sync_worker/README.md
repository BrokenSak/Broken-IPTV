# Backend (Cloudflare Worker + D1): sincronizzazione e consigli

Tiene allineati **preferiti**, **"Continua a guardare"**, **playlist** (password
comprese) e **impostazioni** tra telefono, TV e PC.
Non c'è niente da gestire: nessun pannello, nessun account, nessun codice da
abilitare. Un dispositivo crea un codice, gli altri lo digitano.

## Cosa vede il server

Dal codice l'app ricava, con PBKDF2, un **id** e una **chiave**. Al server
arrivano solo l'id e un blob già cifrato (AES-GCM): non il codice, non la
chiave. Serve perché dentro "Continua a guardare" ci sono gli indirizzi dei
film, e con Xtream Codes l'indirizzo contiene utente e password. Chi ha il codice
ha quindi anche la playlist: va trattato come una password.

Chi perde il codice e tutti i dispositivi perde i dati: nessuno può recuperarli.

## Prima installazione

Serve un account Cloudflare (gratuito) e Node.js.

```bash
npm install
npx wrangler login
npx wrangler d1 create broken-iptv-sync      # stampa un database_id
cp wrangler.toml.example wrangler.toml       # e incollaci quell'id
npx wrangler d1 execute broken-iptv-sync --remote --file=./schema.sql
npx wrangler deploy
curl https://broken-iptv-sync.<tuo-sottodominio>.workers.dev/health
```

L'indirizzo va in `kDefaultSyncEndpoint` (`lib/state/sync_providers.dart`).
`wrangler.toml` è gitignorato: l'id è legato al tuo account.

## Consigli della Home (facoltativi)

L'app chiede qui l'elenco di tendenze, novità e classifiche, che il Worker prende
da [TMDB](https://www.themoviedb.org) una sezione all'ora (tutte insieme supererebbero
i 10 ms di CPU del piano gratuito). Senza chiave la Home
funziona lo stesso, coi soli dati della playlist.

1. Crea un account su TMDB e, in *Impostazioni → API*, copia il **token di accesso
   in lettura** (quello lungo).
2. Salvalo come secret, mai nel repo:

   ```bash
   npx wrangler secret put TMDB_TOKEN
   ```

3. Controlla: `curl https://<il-tuo-worker>.workers.dev/v1/discover`. All'inizio
   risponde `404`: ogni richiesta prepara una sezione, dopo sette ci sono tutte.

L'uso gratuito di TMDB è **solo non commerciale** e chiede di citarli: la frase è
in Impostazioni → Crediti; le loro regole chiedono anche il logo, da scaricare dal
sito TMDB.

Con la stessa chiave l'app trova anche il numero TMDB di una serie dal nome
(`/v1/series?q=`), quando il pannello non lo manda, e da quello il numero IMDb
(`/v1/series?id=`): le servono per «Salta riassunto» e «Salta sigla». I tempi invece
li chiede da sé a [TheIntroDB](https://theintrodb.org), [SkipDB](https://skipdb.tv) e
[IntroDB](https://introdb.app). ⚠️ Non farli passare di qui: le condizioni d'uso del
primo (4.3) vietano i server intermedi.

## Aggiornare dalla versione col pannello

L'ordine conta: **prima il server, poi l'app**. L'app nuova non funziona col
Worker vecchio; l'app vecchia invece continua a funzionare col Worker nuovo.

1. Aggiungi a `wrangler.toml` le sezioni `[[ratelimits]]` e `[triggers]` di
   `wrangler.toml.example`.
2. Crea la tabella nuova e pubblica:

   ```bash
   npx wrangler d1 execute broken-iptv-sync --remote --file=./migrations/005_sync_cifrata.sql
   npx wrangler deploy
   ```

3. Pubblica l'app nuova. Chi sincronizzava già tiene codice e cronologia: il
   primo avvio li travasa nel formato cifrato.
4. Quando **tutti** i dispositivi sono aggiornati e hanno sincronizzato, togli
   ciò che non serve più. ⚠️ Non si torna indietro:

   ```bash
   npx wrangler d1 execute broken-iptv-sync --remote --file=./migrations/006_via_il_pannello.sql
   npx wrangler d1 execute broken-iptv-sync --remote --file=./migrations/007_via_il_vecchio_formato.sql
   npx wrangler secret delete ADMIN_TOKEN
   ```

Finché convivono, un dispositivo vecchio e uno nuovo **non si vedono** fra loro.

## API

| Metodo | Percorso         | Risposta                                                        |
| ------ | ---------------- | --------------------------------------------------------------- |
| GET    | `/v2/blob/<id>`  | `{"v":2,"data":"…"}` con `ETag`, `404` se non c'è nulla          |
| PUT    | `/v2/blob/<id>`  | richiede `If-Match` o `If-None-Match: *`; `412` se è cambiato    |
| DELETE | `/v2/blob/<id>`  | dimentica il blob                                               |
| GET    | `/v1/blob/<cod>` | vecchio formato, solo per i codici già esistenti                |
| PUT    | `/v1/blob/<cod>` | come sopra; `410` per un codice che non c'era                   |
| GET    | `/v1/discover`   | i consigli della Home, `404` se non configurati                 |
| GET    | `/v1/series?q=` | le serie con quel nome su TMDB, `404` se manca la chiave          |
| GET    | `/health`        | `{"ok":true}`                                                   |

## Note

- La fusione avviene **nell'app**: vince la modifica più recente e le rimozioni
  viaggiano come tombstone. Se due dispositivi scrivono insieme, il secondo
  riceve `412`, rilegge, rifonde e riprova.
- Il servizio è aperto a chi ha l'app: lo proteggono un freno di circa 60
  richieste al minuto per rete, il limite di 1 MB per blob e un tetto di 400
  blob (che anche pieni stanno nei 500 MB del piano gratuito).
- I blob non scritti da un anno vengono cancellati. Chi usa ancora l'app li
  ricarica da solo al primo avvio.

```bash
npm test
```
