import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/no_retry.dart';
import '../core/off_thread.dart';
import '../core/title_match.dart';
import '../data/models/series_item.dart';
import '../data/models/vod_item.dart';
import '../data/services/storage_service.dart';
import 'series_providers.dart';
import 'vod_providers.dart';

/// Come ordinare film e serie.
enum CatalogSort {
  original('Come nella playlist'),
  name('Nome'),
  rating('Più votati'),
  recent('Più recenti');

  const CatalogSort(this.label);
  final String label;
}

/// L'ordine scelto, ricordato fra un avvio e l'altro; film e serie hanno
/// ciascuno il suo.
class CatalogSortNotifier extends Notifier<CatalogSort> {
  CatalogSortNotifier(this._key);

  final String _key;

  @override
  CatalogSort build() {
    final saved = StorageService.prefsBox.get(_key);
    return CatalogSort.values.where((s) => s.name == saved).firstOrNull ??
        CatalogSort.original;
  }

  void set(CatalogSort sort) {
    StorageService.prefsBox.put(_key, sort.name);
    state = sort;
  }
}

final vodSortProvider =
    NotifierProvider<CatalogSortNotifier, CatalogSort>(() => CatalogSortNotifier('sort_vod'));
final seriesSortProvider = NotifierProvider<CatalogSortNotifier, CatalogSort>(
    () => CatalogSortNotifier('sort_series'));

/// Ordina senza toccare l'originale. A parità resta l'ordine della playlist.
List<T> sortCatalog<T>(
  List<T> items,
  CatalogSort sort, {
  required String Function(T) name,
  required double? Function(T) rating,
  required int Function(T) added,
}) {
  if (sort == CatalogSort.original) return items;
  // La chiave si calcola una volta per titolo, non a ogni confronto.
  final keyed = [
    for (final (i, item) in items.indexed)
      (
        item: item,
        i: i,
        text: sort == CatalogSort.name ? foldTitle(name(item)) : '',
        number: switch (sort) {
          CatalogSort.rating => rating(item) ?? 0,
          CatalogSort.recent => added(item),
          _ => 0,
        },
      ),
  ]..sort((a, b) {
      final c = sort == CatalogSort.name
          ? a.text.compareTo(b.text)
          : b.number.compareTo(a.number);
      return c != 0 ? c : a.i.compareTo(b.i);
    });
  return [for (final k in keyed) k.item];
}

Future<List<VodItem>> _sortVod(List<VodItem> items, CatalogSort sort) => offThread(
      items.length * 100,
      () => sortCatalog(items, sort,
          name: (m) => m.name, rating: (m) => m.rating, added: (m) => m.added),
    );

Future<List<SeriesItem>> _sortSeries(List<SeriesItem> items, CatalogSort sort) => offThread(
      items.length * 100,
      () => sortCatalog(items, sort,
          name: (s) => s.name, rating: (s) => s.rating, added: (s) => s.added),
    );

/// Tutti i film nell'ordine scelto.
final sortedVodProvider = FutureProvider<List<VodItem>>((ref) async {
  final sort = ref.watch(vodSortProvider);
  final all = await ref.watch(allVodProvider.future);
  return sort == CatalogSort.original ? all : _sortVod(all, sort);
}, retry: mai);

/// Tutte le serie nell'ordine scelto.
final sortedSeriesProvider = FutureProvider<List<SeriesItem>>((ref) async {
  final sort = ref.watch(seriesSortProvider);
  final all = await ref.watch(allSeriesProvider.future);
  return sort == CatalogSort.original ? all : _sortSeries(all, sort);
}, retry: mai);
