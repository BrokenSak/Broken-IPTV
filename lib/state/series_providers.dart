import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/no_retry.dart';
import '../data/models/series_item.dart';
import '../data/models/xtream_category.dart';
import '../data/repositories/series_repository.dart';
import 'live_providers.dart' show xtreamSessionProvider, NoActivePlaylistException;

final seriesRepositoryProvider = FutureProvider<SeriesRepository?>((ref) async {
  final session = await ref.watch(xtreamSessionProvider.future);
  if (session == null) return null;
  return SeriesRepository(session);
}, retry: mai);

final seriesCategoriesProvider = FutureProvider<List<XtreamCategory>>((ref) async {
  final repo = await ref.watch(seriesRepositoryProvider.future);
  if (repo == null) throw const NoActivePlaylistException();
  return repo.getCategories();
}, retry: mai);

final seriesDetailProvider = FutureProvider.family<SeriesDetail, String>((ref, seriesId) async {
  final repo = await ref.watch(seriesRepositoryProvider.future);
  if (repo == null) throw Exception('Nessun profilo selezionato');
  return repo.getDetail(seriesId);
}, retry: mai);

/// All series across categories, for in-catalog search.
final allSeriesProvider = FutureProvider<List<SeriesItem>>((ref) async {
  final repo = await ref.watch(seriesRepositoryProvider.future);
  if (repo == null) throw const NoActivePlaylistException();
  return repo.getAllItems();
}, retry: mai);


/// Derived from [allSeriesProvider] so the full-catalog download happens once
/// (it used to fire its own parallel getAllItems() on screen open).
final seriesCategoryCountsProvider = FutureProvider<Map<String, int>>((ref) async {
  final List<SeriesItem> all;
  try {
    all = await ref.watch(allSeriesProvider.future);
  } on NoActivePlaylistException {
    return const {};
  }
  final counts = <String, int>{};
  for (final s in all) {
    counts[s.categoryId] = (counts[s.categoryId] ?? 0) + 1;
  }
  return counts;
}, retry: mai);
