import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/adult_filter.dart';
import '../core/no_retry.dart';
import '../data/models/channel.dart';
import '../data/models/series_item.dart';
import '../data/models/vod_item.dart';
import '../data/models/xtream_category.dart';
import 'adult_lock_provider.dart';
import 'live_providers.dart';
import 'series_providers.dart';
import 'vod_providers.dart';

class SearchResults {
  const SearchResults({required this.channels, required this.movies, required this.series});

  static const empty = SearchResults(channels: [], movies: [], series: []);

  final List<Channel> channels;
  final List<VodItem> movies;
  final List<SeriesItem> series;

  bool get isEmpty => channels.isEmpty && movies.isEmpty && series.isEmpty;
}

/// Le categorie che la ricerca non deve pescare: quelle per adulti, tranne
/// quando le hai appena sbloccate col PIN. Stessa regola delle altre viste
/// d'insieme.
Provider<Set<String>> _hidden(FutureProvider<List<XtreamCategory>> categories) =>
    Provider((ref) {
      if (ref.watch(adultLockProvider).unlocked) return const {};
      return {
        for (final c in ref.watch(categories).value ?? const <XtreamCategory>[])
          if (isAdultCategory(c.name)) c.id,
      };
    });

final hiddenLiveCategoriesProvider = _hidden(liveCategoriesProvider);
final hiddenVodCategoriesProvider = _hidden(vodCategoriesProvider);
final hiddenSeriesCategoriesProvider = _hidden(seriesCategoriesProvider);

final searchProvider = FutureProvider.family<SearchResults, String>((ref, query) async {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return SearchResults.empty;

  final liveRepo = await ref.watch(liveRepositoryProvider.future);
  final vodRepo = await ref.watch(vodRepositoryProvider.future);
  final seriesRepo = await ref.watch(seriesRepositoryProvider.future);

  final channels = liveRepo != null ? await liveRepo.getAllChannels() : const <Channel>[];
  final movies = vodRepo != null ? await vodRepo.getAllItems() : const <VodItem>[];
  final series = seriesRepo != null ? await seriesRepo.getAllItems() : const <SeriesItem>[];

  // Prima di mostrare qualcosa bisogna sapere quali categorie sono per adulti.
  for (final categories in [
    liveCategoriesProvider,
    vodCategoriesProvider,
    seriesCategoriesProvider,
  ]) {
    try {
      await ref.watch(categories.future);
    } catch (_) {}
  }
  final hiddenLive = ref.watch(hiddenLiveCategoriesProvider);
  final hiddenVod = ref.watch(hiddenVodCategoriesProvider);
  final hiddenSeries = ref.watch(hiddenSeriesCategoriesProvider);

  return SearchResults(
    channels: channels.where((c) => !hiddenLive.contains(c.categoryId) && c.name.toLowerCase().contains(q)).toList(),
    movies: movies.where((m) => !hiddenVod.contains(m.categoryId) && m.name.toLowerCase().contains(q)).toList(),
    series: series.where((s) => !hiddenSeries.contains(s.categoryId) && s.name.toLowerCase().contains(q)).toList(),
  );
}, retry: mai);
