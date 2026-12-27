import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';
import { beforeEach, test } from 'node:test';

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
const call = (method, path, { body, headers } = {}) =>
  worker.fetch(new Request(`https://x${path}`, { method, body, headers }), env);
const put = (data, headers) =>
  call('PUT', `/v2/blob/${ID}`, { body: JSON.stringify({ v: 2, data }), headers });
const NEW = { 'if-none-match': '*' };

beforeEach(() => {
  env = { DB: new FakeD1() };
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
  await worker.scheduled({}, env);
  assert.equal((await call('GET', `/v2/blob/${ID}`)).status, 200);
  assert.equal((await call('GET', `/v2/blob/${'b'.repeat(64)}`)).status, 404);
});
