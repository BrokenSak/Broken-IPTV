import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';
import { afterEach, beforeEach, test } from 'node:test';

import worker from '../src/index.js';

/** D1 ridotto all'osso sopra SQLite vero: le query girano davvero. */
class FakeD1 {
  constructor() {
    this.db = new DatabaseSync(':memory:');
    this.db.exec(readFileSync(new URL('../schema.sql', import.meta.url), 'utf8'));
  }
  prepare(sql) {
    const stmt = this.db.prepare(sql);
    const bound = (args) => ({
      first: async () => stmt.get(...args) ?? null,
      all: async () => ({ results: stmt.all(...args) }),
      run: async () => ({ meta: { changes: Number(stmt.run(...args).changes) } }),
    });
    return { ...bound([]), bind: (...args) => bound(args) };
  }
  async batch(list) {
    return Promise.all(list.map((s) => s.run()));
  }
}

const ID = 'a'.repeat(64);
const CODE = 'ABCDEFGHJKLM';
let env;
let pending;
const ctx = { waitUntil: (p) => pending.push(p) };
const realFetch = globalThis.fetch;
const call = (method, path, { body, headers } = {}) =>
  worker.fetch(new Request(`https://x${path}`, { method, body, headers }), env, ctx);
const put = (data, headers) =>
  call('PUT', `/v2/blob/${ID}`, { body: JSON.stringify({ v: 2, data }), headers });
const NEW = { 'if-none-match': '*' };

beforeEach(() => {
  env = { DB: new FakeD1() };
  pending = [];
});

afterEach(() => {
  globalThis.fetch = realFetch;
});

test('un codice nuovo funziona da solo, senza che nessuno lo abiliti', async () => {
  assert.equal((await call('GET', `/v2/blob/${ID}`)).status, 404);
  const created = await put('QUJD', NEW);
  assert.equal(created.status, 200);
  assert.equal(created.headers.get('etag'), '"1"');
  const got = await call('GET', `/v2/blob/${ID}`);
  assert.deepEqual(await got.json(), { v: 2, data: 'QUJD' });
  assert.equal(got.headers.get('etag'), '"1"');
});

test('chi scrive su una versione vecchia viene fermato e non cancella niente', async () => {
  await put('QUJD', NEW);
  assert.equal((await put('REVG', { 'if-match': '"1"' })).status, 200);
  assert.equal((await put('R0hJ', { 'if-match': '"1"' })).status, 412);
  const got = await call('GET', `/v2/blob/${ID}`);
  assert.equal((await got.json()).data, 'REVG');
  assert.equal(got.headers.get('etag'), '"2"');
});

test('chi ha già quella versione non la riscarica', async () => {
  await put('QUJD', NEW);
  const same = await call('GET', `/v2/blob/${ID}`, { headers: { 'if-none-match': 'W/"1"' } });
  assert.equal(same.status, 304);
  assert.equal(await same.text(), '');
  await put('REVG', { 'if-match': '"1"' });
  const newer = await call('GET', `/v2/blob/${ID}`, { headers: { 'if-none-match': 'W/"1"' } });
  assert.equal((await newer.json()).data, 'REVG');
});

test('due primi dispositivi insieme: ne passa uno solo', async () => {
  const results = await Promise.all([put('QUJD', NEW), put('REVG', NEW)]);
  assert.deepEqual(results.map((r) => r.status).sort(), [200, 412]);
});

test('senza condizione non si scrive', async () => {
  assert.equal((await put('QUJD', {})).status, 428);
});

test('id e corpi non validi sono rifiutati', async () => {
  assert.equal((await call('GET', '/v2/blob/corto')).status, 400);
  assert.equal((await put('non base64!', NEW)).status, 400);
  assert.equal((await call('PUT', `/v2/blob/${ID}`, { body: 'x', headers: NEW })).status, 400);
  assert.equal((await put('A'.repeat(1024 * 1024 + 4), NEW)).status, 413);
});

test('cancellare fa sparire il blob', async () => {
  await put('QUJD', NEW);
  assert.equal((await call('DELETE', `/v2/blob/${ID}`)).status, 200);
  assert.equal((await call('GET', `/v2/blob/${ID}`)).status, 404);
});

test('vecchio formato: chi c\'era continua, codici nuovi no', async () => {
  const url = `/v1/blob/${CODE}`;
  assert.equal((await call('GET', url)).status, 404);
  assert.equal((await call('PUT', url, { body: '{}' })).status, 410);

  const digest = await crypto.subtle.digest(
    'SHA-256',
    new TextEncoder().encode(`broken-iptv-sync:${CODE}`),
  );
  const id = Buffer.from(digest).toString('hex');
  await env.DB.prepare('INSERT INTO blobs VALUES (?, ?, ?)').bind(id, '{"v":1}', 1).run();
  assert.equal(await (await call('GET', url)).text(), '{"v":1}');
  assert.equal((await call('PUT', url, { body: '{"v":1,"x":2}' })).status, 200);
  assert.equal(await (await call('GET', url)).text(), '{"v":1,"x":2}');
});

test('il pannello non esiste più', async () => {
  for (const path of ['/admin', '/v1/admin/state', '/v1/account/' + 'a'.repeat(32), `/v1/profile/${CODE}`]) {
    assert.equal((await call('GET', path)).status, 404, path);
  }
});

test('il freno risponde 429', async () => {
  env.LIMITER = { limit: async () => ({ success: false }) };
  assert.equal((await call('GET', `/v2/blob/${ID}`)).status, 429);
  assert.equal((await call('GET', '/health')).status, 200);
});

test('la pulizia toglie solo i blob abbandonati', async () => {
  await put('QUJD', NEW);
  await env.DB.prepare('INSERT INTO sync_blobs VALUES (?, ?, 1, ?)').bind('b'.repeat(64), 'QUJD', 1).run();
  await worker.scheduled({ scheduledTime: Date.UTC(2026, 0, 1, 5) }, env);
  assert.equal((await call('GET', `/v2/blob/${'b'.repeat(64)}`)).status, 200);
  await worker.scheduled({ scheduledTime: Date.UTC(2026, 0, 1, 4) }, env);
  assert.equal((await call('GET', `/v2/blob/${ID}`)).status, 200);
  assert.equal((await call('GET', `/v2/blob/${'b'.repeat(64)}`)).status, 404);
});

function fakeTmdb({ down = false } = {}) {
  const calls = [];
  globalThis.fetch = async (url, { headers }) => {
    calls.push(String(url));
    assert.equal(headers.authorization, 'Bearer segreto');
    if (down) return new Response('no', { status: 503 });
    const tv = /\/(tv|discover\/tv|trending\/tv)/.test(new URL(url).pathname);
    const n = Number(new URL(url).searchParams.get('page'));
    const base = { id: n, overview: 'lungo', poster_path: `/${n}.jpg` };
    return Response.json({
      results: [
        tv
          ? { ...base, name: `Serie ${n}`, original_name: `Show ${n}`, first_air_date: '2026-01-02' }
          : { ...base, title: `Film ${n}`, original_title: `Film ${n}`, release_date: '2025-05-01' },
        { id: 99, title: 'No', adult: true },
      ],
    });
  };
  return calls;
}

test('consigli: senza chiave TMDB non ci sono, e l\'app se la cava', async () => {
  assert.equal((await call('GET', '/v1/discover')).status, 404);
});

const discover = async () => {
  const res = await call('GET', '/v1/discover');
  await Promise.all(pending);
  return res;
};

test('consigli: una sezione a richiesta, poi si servono da qui', async () => {
  env.TMDB_TOKEN = 'segreto';
  const calls = fakeTmdb();
  assert.equal((await discover()).status, 404);
  assert.ok(calls.length <= 6, `${calls.length} pagine in un colpo`);

  const first = await (await discover()).json();
  assert.equal(first.complete, false);
  assert.deepEqual(first.sections.map((s) => s.title), ['Di tendenza']);
  assert.deepEqual(first.sections[0].items[0], { k: 'movie', id: 1, t: 'Film 1', y: 2025, p: '/1.jpg' });
  assert.deepEqual(first.sections[0].items[1], { k: 'tv', id: 1, t: 'Serie 1', o: 'Show 1', y: 2026, p: '/1.jpg' });
  assert.ok(first.sections[0].items.every((x) => x.t !== 'No'));

  for (let i = 0; i < 6; i++) await discover();
  const full = await (await discover()).json();
  assert.equal(full.complete, true);
  assert.equal(full.sections.length, 7);
  assert.equal(full.sections[0].title, 'Di tendenza');
  const n = calls.length;
  await discover();
  assert.equal(calls.length, n);
  assert.ok(!JSON.stringify(full).includes('segreto'));
});

test('consigli: richieste insieme non rifanno la stessa sezione', async () => {
  env.TMDB_TOKEN = 'segreto';
  const calls = fakeTmdb();
  await Promise.all([discover(), discover(), discover()]);
  assert.equal(new Set(calls).size, calls.length);
});

test('consigli: con TMDB giù resta l\'elenco di prima, senza insistere', async () => {
  env.TMDB_TOKEN = 'segreto';
  fakeTmdb();
  for (let i = 0; i < 8; i++) await discover();
  const before = await (await discover()).text();
  await env.DB.prepare('UPDATE discover SET refresh_at = 1').run();
  const calls = fakeTmdb({ down: true });
  for (let i = 0; i < 9; i++) assert.equal(await (await discover()).text(), before);
  assert.ok(calls.length > 0);
  const n = calls.length;
  await discover();
  assert.equal(calls.length, n);
});
