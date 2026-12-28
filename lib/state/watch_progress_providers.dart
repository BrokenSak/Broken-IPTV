import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/watch_progress.dart';
import '../data/repositories/watch_progress_repository.dart';
import 'profile_providers.dart';

final watchProgressRepositoryProvider = Provider<WatchProgressRepository>((ref) {
  return WatchProgressRepository();
});

/// Exposes all progress entries and refreshes when any is written.
class WatchProgressNotifier extends Notifier<List<WatchProgress>> {
  @override
  List<WatchProgress> build() {
    ref.watch(selectedProfileIdProvider); // ogni playlist ha i suoi
    return ref.watch(watchProgressRepositoryProvider).getAll();
  }

  Future<void> save(WatchProgress p) async {
    final repo = ref.read(watchProgressRepositoryProvider);
    await repo.save(p);
    state = repo.getAll();
  }

  Future<void> remove(String key) async {
    final repo = ref.read(watchProgressRepositoryProvider);
    await repo.remove(key);
    state = repo.getAll();
  }

  /// Più voci in una volta sola (una stagione intera).
  Future<void> saveAll(Iterable<WatchProgress> items) async {
    final repo = ref.read(watchProgressRepositoryProvider);
    for (final p in items) {
      await repo.save(p);
    }
    state = repo.getAll();
  }

  Future<void> removeAll(Iterable<String> keys) async {
    final repo = ref.read(watchProgressRepositoryProvider);
    for (final key in keys) {
      await repo.remove(key);
    }
    state = repo.getAll();
  }

  /// Toglie una serie da "Continua a guardare". Gli episodi finiti restano
  /// segnati "Visto".
  Future<void> removeSeries(String seriesId) async {
    final repo = ref.read(watchProgressRepositoryProvider);
    for (final p in repo.getAll()) {
      if (p.seriesId != seriesId || p.marked) continue;
      if (p.finished) {
        await repo.save(p.asMarked());
      } else {
        await repo.remove(p.key);
      }
    }
    state = repo.getAll();
  }

  WatchProgress? forVod(String vodId) {
    for (final p in state) {
      if (p.kind == WatchKind.vod && p.vodId == vodId) return p;
    }
    return null;
  }

  WatchProgress? forEpisode(String seriesId, String episodeId) {
    for (final p in state) {
      if (p.kind == WatchKind.series && p.seriesId == seriesId && p.episodeId == episodeId) {
        return p;
      }
    }
    return null;
  }
}

final watchProgressProvider =
    NotifierProvider<WatchProgressNotifier, List<WatchProgress>>(WatchProgressNotifier.new);

/// I film visti fino in fondo, o segnati a mano.
final watchedVodIdsProvider = Provider<Set<String>>((ref) => {
      for (final p in ref.watch(watchProgressProvider))
        if (p.kind == WatchKind.vod && p.finished && p.vodId != null) p.vodId!,
    });
