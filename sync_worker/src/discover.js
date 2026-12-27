/**
 * Consigli per la Home: classifiche e novità di film e serie da TMDB.
 *
 * Qui c'è solo l'elenco dei titoli, uguale per tutti. L'incrocio con la
 * playlist lo fa l'app sul dispositivo: il server non sa chi ha cosa.
 *
 * La chiave TMDB è un secret del Worker (`TMDB_TOKEN`): dentro l'app la
 * leggerebbe chiunque. Senza, la Home funziona lo stesso coi dati della lista.
 */

const API = 'https://api.themoviedb.org/3';

/** Ogni quanto si rifà l'elenco, e quanto si aspetta dopo un fallimento. */
const FRESH_MS = 12 * 60 * 60 * 1000;
const RETRY_MS = 10 * 60 * 1000;

const day = (offset) =>
  new Date(Date.now() + offset * 24 * 60 * 60 * 1000).toISOString().slice(0, 10);

/** Le sezioni, nell'ordine in cui la Home le mostra. */
function sections() {
  return [
    { id: 'trending', title: 'Di tendenza', from: [['movie', 'trending/movie/week', 2], ['tv', 'trending/tv/week', 2]] },
    {
      id: 'new_movies',
      title: 'Film appena usciti',
      from: [['movie', 'discover/movie', 4, {
        sort_by: 'popularity.desc',
        region: 'IT',
        with_release_type: '3|4',
        'release_date.gte': day(-120),
        'release_date.lte': day(0),
      }]],
    },
    {
      id: 'new_series',
      title: 'Serie nuove',
      from: [['tv', 'discover/tv', 3, {
        sort_by: 'popularity.desc',
        'first_air_date.gte': day(-180),
        'first_air_date.lte': day(0),
      }]],
    },
    { id: 'popular_movies', title: 'Film più popolari', from: [['movie', 'movie/popular', 4]] },
    { id: 'popular_series', title: 'Serie più popolari', from: [['tv', 'tv/popular', 4]] },
    { id: 'top_movies', title: 'I migliori film di sempre', from: [['movie', 'movie/top_rated', 5]] },
    { id: 'top_series', title: 'Le migliori serie di sempre', from: [['tv', 'tv/top_rated', 5]] },
  ];
}

function slim(kind, item) {
  const title = item.title ?? item.name;
  if (!item.id || !title || item.adult) return null;
  const year = Number((item.release_date ?? item.first_air_date ?? '').slice(0, 4));
  const original = item.original_title ?? item.original_name;
  return {
    k: kind,
    id: item.id,
    t: title,
    ...(original && original !== title ? { o: original } : {}),
    ...(year ? { y: year } : {}),
    ...(item.poster_path ? { p: item.poster_path } : {}),
  };
}

async function page(token, path, n, params = {}) {
  const query = new URLSearchParams({
    language: 'it-IT', include_adult: 'false', page: String(n), ...params,
  });
  const res = await fetch(`${API}/${path}?${query}`, {
    headers: { authorization: `Bearer ${token}`, accept: 'application/json' },
  });
  if (!res.ok) throw new Error(`TMDB ${res.status} su ${path}`);
  return (await res.json()).results ?? [];
}

async function build(token, { title, from }) {
  const lists = await Promise.all(
    from.map(async ([kind, path, pages, params]) => {
      const all = await Promise.all(
        Array.from({ length: pages }, (_, i) => page(token, path, i + 1, params)),
      );
      return all.flat().map((item) => slim(kind, item)).filter(Boolean);
    }),
  );
  // Film e serie alternati, non prima tutti gli uni e poi gli altri.
  const items = [];
  for (let i = 0; i < Math.max(...lists.map((l) => l.length)); i++) {
    for (const list of lists) if (list[i]) items.push(list[i]);
  }
  const seen = new Set();
  return {
    title,
    items: items.filter((x) => !seen.has(x.k + x.id) && seen.add(x.k + x.id)),
  };
}

const readRows = async (env) =>
  new Map(
    (await env.DB.prepare('SELECT key, data, refresh_at FROM discover').all()).results.map(
      (row) => [row.key, row],
    ),
  );

/**
 * Rifà **una** sezione, la più indietro. Se TMDB non risponde resta quella di
 * prima.
 *
 * ⚠️ Una per volta apposta: il piano gratuito concede 10 ms di CPU a
 * esecuzione, e leggere tutte le pagine insieme li supera.
 */
export async function refreshDiscover(env, rows) {
  if (!env.TMDB_TOKEN) return;
  rows ??= await readRows(env);
  const now = Date.now();
  const due = (s) => rows.get(s.id)?.refresh_at ?? 0;
  const section = sections().sort((a, b) => due(a) - due(b))[0];
  if (due(section) > now) return;

  // Il turno si prende prima di partire: dieci dispositivi che arrivano insieme
  // non devono rifare dieci volte la stessa sezione.
  const claimed = await env.DB.prepare(
    `INSERT INTO discover (key, data, refresh_at) VALUES (?1, '', ?2)
     ON CONFLICT(key) DO UPDATE SET refresh_at = excluded.refresh_at WHERE refresh_at <= ?3`,
  )
    .bind(section.id, now + RETRY_MS, now)
    .run();
  if (!claimed.meta.changes) return;
  try {
    const data = JSON.stringify(await build(env.TMDB_TOKEN, section));
    await env.DB.prepare('UPDATE discover SET data = ?, refresh_at = ? WHERE key = ?')
      .bind(data, now + FRESH_MS, section.id)
      .run();
  } catch (e) {
    console.error(String(e));
  }
}

/**
 * Il corpo da servire, o null se non c'è ancora niente. `complete` dice all'app
 * se può tenerselo per ore o se conviene richiederlo.
 */
export async function readDiscover(env, ctx) {
  const rows = await readRows(env);
  ctx.waitUntil(refreshDiscover(env, rows));
  const all = sections();
  const ready = all.map((s) => rows.get(s.id)?.data).filter(Boolean);
  if (!ready.length) return null;
  // Già JSON: si cuce insieme senza rileggerlo.
  return `{"v":1,"complete":${ready.length === all.length},"sections":[${ready.join(',')}]}`;
}
