import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/no_retry.dart';
import '../data/models/vod_item.dart';
import '../data/models/xtream_category.dart';
import '../data/repositories/vod_repository.dart';
import 'live_providers.dart' show xtreamSessionProvider, NoActivePlaylistException;

final vodRepositoryProvider = FutureProvider<VodRepository?>((ref) async {
  final session = await ref.watch(xtreamSessionProvider.future);
  if (session == null) return null;
  return VodRepository(session);
}, retry: mai);

final vodCategoriesProvider = FutureProvider<List<XtreamCategory>>((ref) async {
  final repo = await ref.watch(vodRepositoryProvider.future);
  if (repo == null) throw const NoActivePlaylistException();
  return repo.getCategories();
}, retry: mai);

final vodDetailProvider = FutureProvider.family<VodDetail, String>((ref, vodId) async {
  final repo = await ref.watch(vodRepositoryProvider.future);
  if (repo == null) throw Exception('Nessun profilo selezionato');
  return repo.getDetail(vodId);
}, retry: mai);

/// All movies across categories, for in-catalog search.
final allVodProvider = FutureProvider<List<VodItem>>((ref) async {
  final repo = await ref.watch(vodRepositoryProvider.future);
  if (repo == null) throw const NoActivePlaylistException();
  return repo.getAllItems();
}, retry: mai);


/// Derived from [allVodProvider] so the full-catalog download happens once
/// (it used to fire its own parallel getAllItems() on screen open).
final vodCategoryCountsProvider = FutureProvider<Map<String, int>>((ref) async {
  final List<VodItem> all;
  try {
    all = await ref.watch(allVodProvider.future);
  } on NoActivePlaylistException {
    return const {};
  }
  final counts = <String, int>{};
  for (final v in all) {
    counts[v.categoryId] = (counts[v.categoryId] ?? 0) + 1;
  }
  return counts;
}, retry: mai);
