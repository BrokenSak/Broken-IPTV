/**
 * Dal nome di una serie al suo numero su TMDB, e da quello al numero IMDb: servono
 * all'app per chiedere agli archivi i tempi di riassunto, sigla e coda.
 *
 * Passa di qui perché la chiave TMDB non può stare nell'app. ⚠️ I tempi invece
 * **non** devono passarci: TheIntroDB vuole che li chieda il dispositivo di chi
 * guarda, e vieta i server intermedi (condizioni d'uso, 4.3).
 */

const API = 'https://api.themoviedb.org/3';

const ask = (env, path) => fetch(`${API}${path}`, {
  headers: { authorization: `Bearer ${env.TMDB_TOKEN}`, accept: 'application/json' },
});

/** `?id=` dà il numero IMDb di quella serie, `?q=` cerca per nome. */
export function series(env, params) {
  return params.has('id') ? imdbOf(env, params.get('id')) : searchSeries(env, params);
}

/** Senza `imdb` vuol dire che TMDB non lo sa; 503 che non lo so io adesso. */
async function imdbOf(env, id) {
  if (!/^[1-9]\d{0,9}$/.test(id)) return { status: 400, body: { error: 'bad_request' } };
  if (!env.TMDB_TOKEN) return { status: 404, body: { error: 'not_available' } };
  try {
    const res = await ask(env, `/tv/${id}/external_ids`);
    if (!res.ok && res.status !== 404) throw new Error(`TMDB ${res.status} cercando il numero IMDb`);
    const imdb = res.ok ? (await res.json()).imdb_id : null;
    return { status: 200, body: { v: 1, ...(/^tt\d+$/.test(imdb ?? '') ? { imdb } : {}) } };
  } catch (e) {
    console.error(String(e));
    return { status: 503, body: { error: 'not_available' } };
  }
}

/**
 * Le serie con quel nome: quale sia lo sceglie l'app, che conosce la playlist.
 * 503 vuol dire «adesso non lo so».
 */
async function searchSeries(env, params) {
  const name = (params.get('q') ?? '').trim();
  if (!name || name.length > 120) return { status: 400, body: { error: 'bad_request' } };
  if (!env.TMDB_TOKEN) return { status: 404, body: { error: 'not_available' } };
  try {
    const query = new URLSearchParams({ query: name, language: 'it-IT', include_adult: 'false' });
    const res = await ask(env, `/search/tv?${query}`);
    if (!res.ok) throw new Error(`TMDB ${res.status} cercando una serie`);
    const items = ((await res.json()).results ?? []).filter((x) => x.id && x.name).map((x) => {
      const year = Number((x.first_air_date ?? '').slice(0, 4));
      return {
        id: x.id,
        t: x.name,
        ...(x.original_name && x.original_name !== x.name ? { o: x.original_name } : {}),
        ...(year ? { y: year } : {}),
        n: x.vote_count ?? 0,
      };
    });
    return { status: 200, body: { v: 1, items } };
  } catch (e) {
    console.error(String(e));
    return { status: 503, body: { error: 'not_available' } };
  }
}
