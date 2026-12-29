/**
 * Dal nome di una serie al suo numero su TMDB: serve all'app per «Salta sigla»,
 * quando il pannello non lo manda.
 *
 * Passa di qui perché la chiave TMDB non può stare nell'app. ⚠️ I tempi delle
 * sigle invece **non** devono passarci: TheIntroDB vuole che li chieda il
 * dispositivo di chi guarda, e vieta i server intermedi (condizioni d'uso, 4.3).
 */

const SEARCH = 'https://api.themoviedb.org/3/search/tv';

/**
 * Le serie con quel nome: quale sia lo sceglie l'app, che conosce la playlist.
 * 503 vuol dire «adesso non lo so».
 */
export async function searchSeries(env, params) {
  const name = (params.get('q') ?? '').trim();
  if (!name || name.length > 120) return { status: 400, body: { error: 'bad_request' } };
  if (!env.TMDB_TOKEN) return { status: 404, body: { error: 'not_available' } };
  try {
    const query = new URLSearchParams({ query: name, language: 'it-IT', include_adult: 'false' });
    const res = await fetch(`${SEARCH}?${query}`, {
      headers: { authorization: `Bearer ${env.TMDB_TOKEN}`, accept: 'application/json' },
    });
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
