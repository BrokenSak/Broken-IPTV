import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/adult_filter.dart';
import '../core/no_retry.dart';
import '../core/off_thread.dart';
import '../core/title_match.dart';
import '../core/under_test.dart';
import '../data/models/series_item.dart';
import '../data/models/vod_item.dart';
import '../data/models/xtream_category.dart';
import '../data/services/discover_service.dart';
import 'catalog_refresh.dart';
import 'live_providers.dart' show xtreamSessionProvider;
import 'profile_providers.dart';
import 'series_providers.dart';
import 'sync_providers.dart';
import 'vod_providers.dart';

/// Un riquadro della Home: sempre un titolo **che è nella playlist**.
class HomeCard {
  const HomeCard({
    required this.isSeries,
    required this.id,
    required this.title,
    this.posterUrl,
  });

  final bool isSeries;
  final String id;
  final String title;
  final String? posterUrl;
}

class HomeRow {
  const HomeRow({required this.title, required this.cards});

  final String title;
  final List<HomeCard> cards;
}

/// Quanti titoli per riga, e sotto quanti la riga non vale la pena.
const kHomeRowMax = 20;
const kHomeRowMin = 3;

/// Compone le righe. Pura: si prova senza rete e gira in un isolate.
List<HomeRow> buildHomeRows({
  required List<VodItem> movies,
  required List<SeriesItem> series,
  required List<DiscoverSection> discover,
}) {
  final movieById = {for (final m in movies) m.streamId: m};
  final seriesById = {for (final s in series) s.seriesId: s};

  Map<String, String> match(bool isSeries) {
    final wanted = <String, DiscoverItem>{
      for (final section in discover)
        for (final i in section.items)
          if (i.isSeries == isSeries) i.tmdbId: i,
    };
    final found = matchTitles(
      isSeries
          ? [
              for (final s in series)
                (id: s.seriesId, name: s.name, year: s.year, tmdbId: s.tmdbId),
            ]
          : [
              for (final m in movies)
                (id: m.streamId, name: m.name, year: m.year, tmdbId: m.tmdbId),
            ],
      [
        for (final i in wanted.values)
          (tmdbId: i.tmdbId, title: i.title, original: i.original, year: i.year),
      ],
    );
    return {
      for (final (n, id) in wanted.keys.indexed)
        if (found[n] != null) id: found[n]!,
    };
  }

  final movieMatch = match(false);
  final seriesMatch = match(true);

  final rows = <HomeRow>[];
  // Ogni titolo compare una volta sola: tendenze e popolari sono quasi uguali.
  final used = <String>{};
  for (final section in discover) {
    final cards = <HomeCard>[];
    for (final i in section.items) {
      final id = (i.isSeries ? seriesMatch : movieMatch)[i.tmdbId];
      if (id == null || used.contains('${i.isSeries}$id')) continue;
      cards.add(HomeCard(
        isSeries: i.isSeries,
        id: id,
        title: i.title,
        posterUrl:
            i.posterUrl ?? (i.isSeries ? seriesById[id]?.coverUrl : movieById[id]?.posterUrl),
      ));
      if (cards.length == kHomeRowMax) break;
    }
    if (cards.length < kHomeRowMin) continue;
    used.addAll(cards.map((c) => '${c.isSeries}${c.id}'));
    rows.add(HomeRow(title: section.title, cards: cards));
  }

  void addFromLibrary(String title, List<HomeCard> cards) {
    // La stessa cosa in HD, 4K e sottotitolata è una voce sola.
    final seen = <String>{};
    final unique = [
      for (final c in cards)
        if (seen.add(bareTitle(c.title))) c,
    ];
    if (unique.length < kHomeRowMin) return;
    rows.add(HomeRow(title: title, cards: unique.take(kHomeRowMax).toList()));
  }

  List<HomeCard> moviesBy(num Function(VodItem) value) => [
        for (final m in _top(movies, value))
          HomeCard(isSeries: false, id: m.streamId, title: m.name, posterUrl: m.posterUrl),
      ];
  List<HomeCard> seriesBy(num Function(SeriesItem) value) => [
        for (final s in _top(series, value))
          HomeCard(isSeries: true, id: s.seriesId, title: s.name, posterUrl: s.coverUrl),
      ];

  // Senza classifiche (server spento, lista tutta particolare) ci si arrangia
  // coi voti del pannello. Il 10 tondo quasi sempre è un voto solo.
  if (rows.isEmpty) {
    num vote(double? r) => r != null && r < 10 ? r : 0;
    addFromLibrary('Film più votati', moviesBy((m) => vote(m.rating)));
    addFromLibrary('Serie più votate', seriesBy((s) => vote(s.rating)));
  }
  addFromLibrary('Ultimi film aggiunti', moviesBy((m) => m.added));
  addFromLibrary('Ultime serie aggiornate', seriesBy((s) => s.added));
  return rows;
}

/// I primi per [value], escludendo chi non ce l'ha.
Iterable<T> _top<T>(List<T> items, num Function(T) value) {
  final sorted = [for (final i in items) if (value(i) > 0) i]
    ..sort((a, b) => value(b).compareTo(value(a)));
  return sorted.take(kHomeRowMax * 4);
}

final discoverServiceProvider = Provider<DiscoverService>((ref) => DiscoverService());

final discoverProvider = FutureProvider<List<DiscoverSection>>((ref) {
  final endpoint = ref.watch(syncProvider.select((s) => s.endpoint));
  return ref.watch(discoverServiceProvider).load(endpoint);
}, retry: mai);

/// Le righe, e la playlist per cui valgono: i numeri dei titoli cambiano da una
/// all'altra, e quelle di prima aprirebbero altri film.
typedef HomeRows = ({String? playlist, List<HomeRow> rows});

/// Le righe della Home.
///
/// ⚠️ I cataloghi si leggono **uno alla volta** e mai durante un aggiornamento:
/// l'abbonamento concede una connessione sola, e l'aggiornamento li sta già
/// scaricando.
final homeRowsProvider = FutureProvider<HomeRows>((ref) async {
  final playlist = ref.watch(selectedProfileIdProvider);
  final refreshing = ref.watch(catalogRefreshingProvider.select((s) => s.inCorso));
  // Resta "in caricamento" (con le righe di prima in vista): quando finisce,
  // questo provider riparte da capo.
  if (refreshing) return Completer<HomeRows>().future;
  // Basta la sessione a dire quando rifarle: guardando anche i cataloghi si
  // ripartirebbe da capo a ognuno che arriva.
  ref.watch(xtreamSessionProvider);

  // L'aggiornamento automatico parte appena la Home si disegna: gli si dà modo
  // di alzare la bandiera.
  await null;

  Future<List<T>> visible<T>(
    FutureProvider<List<XtreamCategory>> categories,
    FutureProvider<List<T>> items,
    String Function(T) category,
  ) async {
    try {
      if (!ref.mounted) return const [];
      final cats = await ref.read(categories.future);
      if (cats.isEmpty || !ref.mounted) return const [];
      final hidden = adultCategoryIds(cats);
      final all = await ref.read(items.future);
      return [for (final i in all) if (!hidden.contains(category(i))) i];
    } catch (_) {
      return const [];
    }
  }

  final movies = await visible(vodCategoriesProvider, allVodProvider, (m) => m.categoryId);
  final series =
      await visible(seriesCategoriesProvider, allSeriesProvider, (s) => s.categoryId);
  if (!ref.mounted || movies.isEmpty && series.isEmpty) {
    return (playlist: playlist, rows: const <HomeRow>[]);
  }
  final discover = await ref.watch(discoverProvider.future);
  return (playlist: playlist, rows: await _build(movies, series, discover));
}, retry: mai);

/// Fuori dal provider: la funzione spedita all'isolate non deve portarsi dietro
/// `ref`.
Future<List<HomeRow>> _build(
  List<VodItem> movies,
  List<SeriesItem> series,
  List<DiscoverSection> discover,
) =>
    offThread(
      underFlutterTest ? 0 : (movies.length + series.length) * 100,
      () => buildHomeRows(movies: movies, series: series, discover: discover),
    );
