/**
 * Broken IPTV — backend di sincronizzazione.
 *
 * Tiene un blob per codice di sincronizzazione (playlist con la password,
 * impostazioni, preferiti, "Continua a guardare") e l'elenco dei consigli della
 * Home: niente pannello, niente account, niente codici da abilitare. Il blob
 * arriva **già cifrato** dal dispositivo; qui non passano né il codice né la
 * chiave, quindi il server non può leggere cosa conserva.
 *
 *   GET    /v2/blob/<id>  -> {"v":2,"data":"…"} + ETag, 404 se non c'è nulla,
 *                            304 se è ancora la versione di If-None-Match
 *   PUT    /v2/blob/<id>  -> crea (If-None-Match: *) o sostituisce
 *                            (If-Match: "<versione>"); 412 se nel frattempo ha
 *                            scritto un altro dispositivo
 *   DELETE /v2/blob/<id>  -> lo dimentica
 *   GET/PUT /v1/blob/<codice> -> vecchio formato, solo per i codici che
 *                            esistono già (vedi [legacy])
 *   GET    /v1/discover   -> i consigli della Home (vedi discover.js)
 *   GET    /v1/series?q=  -> le serie con quel nome su TMDB (vedi series.js)
 *   GET    /v1/series?id= -> il numero IMDb della serie con quel numero TMDB
 *   GET    /health        -> {"ok":true}
 *
 * `<id>` sono 64 cifre esadecimali derivate dal codice (vedi
 * lib/data/services/sync_crypto.dart).
 */

import { readDiscover, refreshDiscover } from './discover.js';
import { series as lookUpSeries } from './series.js';

const ID_RE = /^[0-9a-f]{64}$/;
const CODE_RE = /^[A-Z0-9]{12}$/;
const DATA_RE = /^[A-Za-z0-9+/]+={0,2}$/;

/** Le righe D1 hanno un tetto: ben sotto. */
const MAX_BYTES = 1024 * 1024;

/**
 * Dopo quanto un blob che nessuno scrive più viene cancellato. Non fa perdere
 * niente a chi usa ancora l'app: ogni dispositivo ha la sua copia e al primo
 * avvio, trovando il server vuoto, la ricarica.
 */
const KEEP_MS = 365 * 24 * 60 * 60 * 1000;

/** Quanti codici al massimo: anche tutti pieni, stanno nei 500 MB gratuiti. */
const MAX_BLOBS = 400;

const json = (body, status = 200, headers = {}) =>
  new Response(JSON.stringify(body), {
    status,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      'cache-control': 'no-store',
      ...headers,
    },
  });

const etag = (version) => `"${version}"`;

/** `"7"` o `W/"7"` -> 7; null se non è una versione. */
function parseVersion(header) {
  const m = /^(?:W\/)?"(\d+)"$/.exec((header ?? '').trim());
  return m ? Number(m[1]) : null;
}

async function sha256Hex(input) {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(input));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

/** Il corpo come testo, o null se supera [MAX_BYTES]. */
async function readBody(request) {
  if (Number(request.headers.get('content-length') ?? 0) > MAX_BYTES) return null;
  const bytes = await request.arrayBuffer();
  return bytes.byteLength > MAX_BYTES ? null : new TextDecoder().decode(bytes);
}

function parseJson(raw) {
  try {
    return JSON.parse(raw);
  } catch {
    return undefined;
  }
}

/**
 * Chi sta chiedendo, per il freno. Con IPv6 una casa ha miliardi di indirizzi:
 * conta la sua rete, i primi quattro gruppi.
 */
function caller(ip) {
  if (!ip?.includes(':')) return ip ?? 'sconosciuto';
  const [left, right] = ip.split('::').map((half) => half.split(':').filter(Boolean));
  const zeros = right ? Array(Math.max(0, 8 - left.length - right.length)).fill('0') : [];
  return [...left, ...zeros, ...(right ?? [])].slice(0, 4).join(':');
}

export default {
  async fetch(request, env, ctx) {
    const { pathname, searchParams } = new URL(request.url);
    if (pathname === '/health') return json({ ok: true });

    const v2 = /^\/v2\/blob\/([^/]+)$/.exec(pathname);
    const v1 = /^\/v1\/blob\/([^/]+)$/.exec(pathname);
    const discover = pathname === '/v1/discover';
    const series = pathname === '/v1/series';
    if (!v2 && !v1 && !discover && !series) return json({ error: 'not_found' }, 404);

    // Il servizio è aperto. Il freno rallenta chi esagera, ma è approssimato
    // (ogni sede di Cloudflare conta per sé); lo spazio lo protegge [MAX_BLOBS].
    if (env.LIMITER) {
      const key = caller(request.headers.get('cf-connecting-ip'));
      const { success } = await env.LIMITER.limit({ key });
      if (!success) return json({ error: 'too_many_requests' }, 429, { 'retry-after': '60' });
    }

    if (discover) {
      if (request.method !== 'GET') return json({ error: 'method_not_allowed' }, 405);
      const data = await readDiscover(env, ctx);
      if (!data) return json({ error: 'not_available' }, 404);
      return new Response(data, {
        headers: {
          'content-type': 'application/json; charset=utf-8',
          'cache-control': 'public, max-age=3600',
        },
      });
    }

    if (series) {
      if (request.method !== 'GET') return json({ error: 'method_not_allowed' }, 405);
      const { status, body } = await lookUpSeries(env, searchParams);
      return json(body, status);
    }

    return v2 ? blob(request, env, v2[1]) : legacy(request, env, v1[1]);
  },

  /** Ogni ora una sezione dei consigli; una volta al giorno la pulizia. */
  async scheduled(event, env) {
    await refreshDiscover(env);
    if (new Date(event.scheduledTime).getUTCHours() !== 4) return;
    const before = Date.now() - KEEP_MS;
    await env.DB.batch([
      env.DB.prepare('DELETE FROM sync_blobs WHERE updated_at < ?').bind(before),
      env.DB.prepare('DELETE FROM blobs WHERE updated_at < ?').bind(before),
    ]);
  },
};

async function blob(request, env, id) {
  if (!ID_RE.test(id)) return json({ error: 'bad_id' }, 400);

  if (request.method === 'GET') {
    const row = await env.DB.prepare('SELECT data, version FROM sync_blobs WHERE id = ?')
      .bind(id)
      .first();
    if (!row) return json({ error: 'empty' }, 404);
    const headers = { etag: etag(row.version), 'cache-control': 'no-store' };
    // Chi ha già questa versione non la riscarica: con l'app aperta si chiede
    // ogni due minuti, e quasi sempre non è cambiato niente.
    if (parseVersion(request.headers.get('if-none-match')) === row.version) {
      return new Response(null, { status: 304, headers });
    }
    return json({ v: 2, data: row.data }, 200, headers);
  }

  if (request.method === 'PUT') {
    const raw = await readBody(request);
    if (raw === null) return json({ error: 'too_large' }, 413);
    const body = parseJson(raw);
    if (body?.v !== 2 || typeof body.data !== 'string' || !DATA_RE.test(body.data)) {
      return json({ error: 'bad_body' }, 400);
    }

    // La condizione sta DENTRO la query: leggere la versione e scrivere in due
    // passi riaprirebbe proprio la finestra che si vuole chiudere.
    const now = Date.now();
    if (request.headers.get('if-none-match')?.trim() === '*') {
      const done = await env.DB.prepare(
        `INSERT INTO sync_blobs (id, data, version, updated_at)
         SELECT ?, ?, 1, ?
          WHERE (SELECT COUNT(*) FROM (SELECT 1 FROM sync_blobs LIMIT ${MAX_BLOBS})) < ${MAX_BLOBS}
         ON CONFLICT(id) DO NOTHING`,
      )
        .bind(id, body.data, now)
        .run();
      if (done.meta.changes) return json({ ok: true }, 200, { etag: etag(1) });
      const taken = await env.DB.prepare('SELECT 1 FROM sync_blobs WHERE id = ?').bind(id).first();
      return taken ? json({ error: 'conflict' }, 412) : json({ error: 'full' }, 507);
    }

    const version = parseVersion(request.headers.get('if-match'));
    if (version === null) return json({ error: 'precondition_required' }, 428);
    const done = await env.DB.prepare(
      `UPDATE sync_blobs SET data = ?, version = version + 1, updated_at = ?
        WHERE id = ? AND version = ?`,
    )
      .bind(body.data, now, id, version)
      .run();
    if (!done.meta.changes) return json({ error: 'conflict' }, 412);
    return json({ ok: true }, 200, { etag: etag(version + 1) });
  }

  if (request.method === 'DELETE') {
    await env.DB.prepare('DELETE FROM sync_blobs WHERE id = ?').bind(id).run();
    return json({ ok: true });
  }

  return json({ error: 'method_not_allowed' }, 405);
}

/**
 * Il formato di prima (non cifrato), tenuto in vita quanto basta: l'app nuova
 * lo legge una volta per portarsi dietro i dati, quella vecchia continua a
 * funzionare finché non si aggiorna. Codici nuovi qui **non se ne creano**.
 */
async function legacy(request, env, rawCode) {
  const code = rawCode.toUpperCase().replace(/[^A-Z0-9]/g, '');
  if (!CODE_RE.test(code)) return json({ error: 'bad_code' }, 400);
  const id = await sha256Hex(`broken-iptv-sync:${code}`);

  if (request.method === 'GET') {
    const row = await env.DB.prepare('SELECT data FROM blobs WHERE id = ?').bind(id).first();
    if (!row) return json({ error: 'empty' }, 404);
    return new Response(row.data, {
      headers: {
        'content-type': 'application/json; charset=utf-8',
        'cache-control': 'no-store',
      },
    });
  }

  if (request.method === 'PUT') {
    const raw = await readBody(request);
    if (raw === null) return json({ error: 'too_large' }, 413);
    if (parseJson(raw) === undefined) return json({ error: 'bad_json' }, 400);
    const done = await env.DB.prepare('UPDATE blobs SET data = ?, updated_at = ? WHERE id = ?')
      .bind(raw, Date.now(), id)
      .run();
    if (!done.meta.changes) return json({ error: 'update_required' }, 410);
    return json({ ok: true });
  }

  return json({ error: 'method_not_allowed' }, 405);
}
