import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/adult_filter.dart';
import '../core/no_retry.dart';
import '../data/services/adult_memory.dart';
import '../data/services/skip_times_service.dart';
import 'profile_providers.dart';
import 'series_providers.dart';
import 'sync_providers.dart';

final skipTimesServiceProvider = Provider<SkipTimesService>((ref) => SkipTimesService());

/// Una puntata, e quanto dura davvero il suo video.
typedef PlayedEpisode = ({String seriesId, String episodeId, Duration video});

/// Riassunto, sigla e titoli di coda della puntata; null quando non si chiedono.
///
/// Si chiede una volta sola: se la rete non c'è, il lettore fa come se i tempi
/// non esistessero e non insiste. I valori che arrivano dopo il primo riempiono i
/// buchi, non cambiano ciò che già si sapeva.
final skipTimesProvider =
    StreamProvider.autoDispose.family<SkipTimes?, PlayedEpisode>((ref, played) async* {
  // Finché non c'è altro da dire.
  yield null;
  final detail = await ref.read(seriesDetailProvider(played.seriesId).future);
  final episode = [
    for (final season in detail.episodesBySeason.values) ...season,
  ].where((e) => e.id == played.episodeId).firstOrNull;
  // Gli speciali hanno una numerazione diversa in ogni archivio.
  if (episode == null || episode.season < 1 || episode.episodeNum < 1) return;
  if (!ref.mounted || !_isKnownClean(ref, played.seriesId, detail.categoryId)) return;

  final service = ref.read(skipTimesServiceProvider);
  final endpoint = ref.read(syncProvider).endpoint;
  final tmdbId =
      detail.tmdbId ?? await service.findSeries(endpoint, detail.name, detail.year);
  if (tmdbId == null) return;
  yield* service.load(
    endpoint: endpoint,
    tmdbId: tmdbId,
    season: episode.season,
    episode: episode.episodeNum,
    video: played.video,
  );
}, retry: mai);

/// Di una serie per adulti, o che nessuno ha ancora classificato, non si chiede
/// niente a nessuno.
bool _isKnownClean(Ref ref, String seriesId, String? categoryId) {
  // Solo se le categorie ci sono già: chiederle adesso sarebbe una domanda in
  // più al pannello, a video in corso.
  final category = !ref.exists(seriesCategoriesProvider)
      ? null
      : ref
          .read(seriesCategoriesProvider)
          .value
          ?.where((c) => c.id == categoryId)
          .firstOrNull;
  final verdicts = [
    if (category != null) isAdultCategory(category.name),
    ?AdultMemory.verdetto(
        ref.read(selectedProfileIdProvider) ?? '', AdultMemory.series, seriesId),
  ];
  return verdicts.isNotEmpty && !verdicts.contains(true);
}
