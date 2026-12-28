import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/adult_filter.dart';
import '../core/no_retry.dart';
import '../core/off_thread.dart';
import '../core/title_match.dart';
import '../data/models/channel.dart';
import '../data/models/series_item.dart';
import '../data/models/vod_item.dart';
import '../data/models/xtream_category.dart';
import 'adult_lock_provider.dart';
import 'catalog_sort.dart';
import 'live_providers.dart';
import 'series_providers.dart';
import 'vod_providers.dart';

class SearchResults {
  const SearchResults({
    required this.channels,
    required this.movies,
    required this.series,
    this.partial = false,
  });

  static const empty = SearchResults(channels: [], movies: [], series: []);

  final List<Channel> channels;
  final List<VodItem> movies;
  final List<SeriesItem> series;

  /// Un catalogo non ha risposto: può mancare qualcosa.
  final bool partial;

  bool get isEmpty => channels.isEmpty && movies.isEmpty && series.isEmpty;
}

/// Le categorie che la ricerca non deve pescare: quelle per adulti, tranne
/// quando le hai appena sbloccate col PIN. Stessa regola delle altre viste
/// d'insieme. `null` finché non si sa quali sono: nel dubbio, niente.
Provider<Set<String>?> _hidden(FutureProvider<List<XtreamCategory>> categories) =>
    Provider((ref) {
      if (ref.watch(adultLockProvider).unlocked) return const {};
      final cats = ref.watch(categories);
      // Mentre si ricarica il valore è quello di prima: magari di un'altra
      // playlist.
      if (cats.isLoading || cats.hasError || cats.requireValue.isEmpty) return null;
      return adultCategoryIds(cats.requireValue);
    });

final hiddenLiveCategoriesProvider = _hidden(liveCategoriesProvider);
final hiddenVodCategoriesProvider = _hidden(vodCategoriesProvider);
final hiddenSeriesCategoriesProvider = _hidden(seriesCategoriesProvider);

/// Un catalogo coi nomi già pronti da confrontare: prepararli costa più che
/// cercarci dentro, e la ricerca riparte a ogni lettera.
typedef _Index<T> = ({List<T> items, List<String> names});

FutureProvider<_Index<T>> _index<T>(
        FutureProvider<List<T>> catalog, String Function(T) name) =>
    FutureProvider.autoDispose((ref) async {
      // A ogni lettera la ricerca di prima si chiude: l'indice le sopravvive un
      // minuto, se no su centomila titoli si rifarebbe ogni volta.
      final link = ref.keepAlive();
      Timer? expiry;
      ref
        ..onCancel(() => expiry = Timer(const Duration(minutes: 1), link.close))
        ..onResume(() => expiry?.cancel())
        ..onDispose(() => expiry?.cancel());
      final items = await ref.watch(catalog.future);
      return (items: items, names: await _foldAll([for (final i in items) name(i)]));
    }, retry: mai);

/// Fuori dal provider: la funzione spedita all'isolate non deve portarsi dietro
/// `ref`.
Future<List<String>> _foldAll(List<String> names) =>
    offThread(names.length * 100, () => [for (final n in names) foldForSearch(n)]);

/// Quello che serve per cercare in un catalogo.
typedef _Source<T> = ({
  FutureProvider<List<XtreamCategory>> categories,
  Provider<Set<String>?> hidden,
  FutureProvider<_Index<T>> index,
  String Function(T) category,
});

final _Source<Channel> _channels = (
  categories: liveCategoriesProvider,
  hidden: hiddenLiveCategoriesProvider,
  index: _index(allChannelsProvider, (c) => c.name),
  category: (c) => c.categoryId,
);
final _Source<VodItem> _movies = (
  categories: vodCategoriesProvider,
  hidden: hiddenVodCategoriesProvider,
  index: _index(sortedVodProvider, (m) => m.name),
  category: (m) => m.categoryId,
);
final _Source<SeriesItem> _series = (
  categories: seriesCategoriesProvider,
  hidden: hiddenSeriesCategoriesProvider,
  index: _index(sortedSeriesProvider, (s) => s.name),
  category: (s) => s.categoryId,
);

/// I titoli che contengono [query], senza badare a maiuscole, accenti e
/// trattini. Prima quelli in cui una parola comincia così: cercando "rai",
/// "Ucraina 24" viene dopo "Rai 1".
List<T> _find<T>(_Index<T> index, String query, bool Function(T) isHidden) {
  final q = foldForSearch(query);
  if (q.isEmpty) return const [];
  final wordStart = ' $q';
  // "spiderman" deve trovare anche "Spider-Man".
  final joined = q.length > 3 && !q.contains(' ');
  final first = <T>[], rest = <T>[];
  for (final (n, name) in index.names.indexed) {
    final List<T> into;
    if (name.startsWith(q) || name.contains(wordStart)) {
      into = first;
    } else if (name.contains(q) || joined && name.replaceAll(' ', '').contains(q)) {
      into = rest;
    } else {
      continue;
    }
    final item = index.items[n];
    if (!isHidden(item)) into.add(item);
  }
  return first..addAll(rest);
}

/// La ricerca dentro una sezione.
AsyncValue<List<T>> _searchIn<T>(Ref ref, _Source<T> source, String query) {
  final index = ref.watch(source.index);
  final hidden = ref.watch(source.hidden);
  if (hidden != null) {
    return index.whenData(
        (i) => _find(i, query, (item) => hidden.contains(source.category(item))));
  }
  final cats = ref.watch(source.categories);
  if (cats.isLoading) return const AsyncLoading();
  return cats.whenData((_) => const []);
}

final channelSearchProvider = Provider.autoDispose
    .family<AsyncValue<List<Channel>>, String>((ref, q) => _searchIn(ref, _channels, q));
final movieSearchProvider = Provider.autoDispose
    .family<AsyncValue<List<VodItem>>, String>((ref, q) => _searchIn(ref, _movies, q));
final seriesSearchProvider = Provider.autoDispose
    .family<AsyncValue<List<SeriesItem>>, String>((ref, q) => _searchIn(ref, _series, q));

/// La ricerca in tutta la playlist.
///
/// ⚠️ Un catalogo alla volta: se non sono già in memoria sono tre scaricamenti,
/// e l'abbonamento concede una connessione sola.
final searchProvider =
    FutureProvider.autoDispose.family<SearchResults, String>((ref, query) async {
  if (foldForSearch(query).isEmpty) return SearchResults.empty;

  Object? failure;
  Future<List<T>> find<T>(_Source<T> source) async {
    try {
      await ref.watch(source.categories.future);
      final index = await ref.watch(source.index.future);
      final hidden = ref.watch(source.hidden);
      if (hidden == null) return const [];
      return _find(index, query, (item) => hidden.contains(source.category(item)));
    } catch (e) {
      failure = e;
      return const [];
    }
  }

  final channels = await find(_channels);
  final movies = await find(_movies);
  final series = await find(_series);
  final results = SearchResults(
      channels: channels, movies: movies, series: series, partial: failure != null);
  if (results.isEmpty && failure != null) throw failure!;
  return results;
}, retry: mai);
