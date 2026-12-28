import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/adult_filter.dart';
import '../core/portable.dart';
import '../data/models/download_item.dart';
import '../data/repositories/downloads_repository.dart';
import '../data/services/adult_memory.dart';
import '../data/services/download_service.dart';
import 'adult_lock_provider.dart';
import 'live_providers.dart';
import 'profile_providers.dart';
import 'resume.dart';
import 'series_providers.dart';
import 'vod_providers.dart';

final downloadServiceProvider = Provider<DownloadService>((ref) => DownloadService());
final downloadsRepositoryProvider =
    Provider<DownloadsRepository>((ref) => DownloadsRepository());

/// Orchestrates offline downloads: one active transfer at a time (a queue), so
/// the app never opens several parallel connections to the panel — the same
/// flood-protection concern that shaped the EPG/catalog code. Progress updates
/// stream to the UI; state is persisted on transitions and periodically.
class DownloadsNotifier extends Notifier<List<DownloadItem>> {
  final _tokens = <String, CancelToken>{};
  bool _pumping = false;

  @override
  List<DownloadItem> build() {
    final repo = ref.watch(downloadsRepositoryProvider);
    // Anything not completed on load was interrupted by an app close (partial
    // files were removed on error): surface as failed so the user can retry.
    final portable = Portable.dataPath;
    final items = repo.getAll().map((it) {
      final saved = it.filePath;
      if (portable != null && saved != null) {
        it = it.copyWith(filePath: Portable.rebaseDownload(saved, portable));
      }
      return it.isCompleted
          ? it
          : it.copyWith(status: DownloadStatus.failed, error: 'Interrotto');
    }).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return items;
  }

  DownloadItem? byKey(String key) => state.where((it) => it.key == key).firstOrNull;

  /// Queues [template] for download. No-op if it is already downloaded or in
  /// flight; a previously failed entry is re-queued (retry).
  Future<void> enqueue(DownloadItem template) async {
    final existing = byKey(template.key);
    if (existing?.isCompleted ?? false) return;
    if (existing == null || !existing.isActive) {
      await _upsert(template.copyWith(
        status: DownloadStatus.queued,
        received: 0,
        total: 0,
        error: null,
        adult: _isAdult(template),
      ));
    }
    // Anche se c'era già: la fila può essere ferma, vedi [_pump].
    unawaited(_pump());
  }

  /// È per adulti? Si guarda adesso che la scheda è aperta: dopo, senza rete,
  /// non ci sarebbe modo di saperlo. Null se non si sa.
  bool? _isAdult(DownloadItem item) {
    final (id, categories) = switch (item) {
      DownloadItem(:final vodId?) => (
          ref.exists(vodDetailProvider(vodId))
              ? ref.read(vodDetailProvider(vodId)).value?.categoryId
              : null,
          vodCategoriesProvider,
        ),
      DownloadItem(:final seriesId?) => (
          ref.exists(seriesDetailProvider(seriesId))
              ? ref.read(seriesDetailProvider(seriesId)).value?.categoryId
              : null,
          seriesCategoriesProvider,
        ),
      _ => (null, vodCategoriesProvider),
    };
    if (id == null || !ref.exists(categories)) return null;
    final known = ref.read(categories).value ?? const [];
    return known.isEmpty ? null : adultCategoryIds(known).contains(id);
  }

  Future<void> retry(String key) async {
    final item = byKey(key);
    if (item == null || item.isActive) return;
    await _upsert(
        item.copyWith(status: DownloadStatus.queued, received: 0, total: 0, error: null));
    unawaited(_pump());
  }

  /// Cancels (if active) and deletes the entry and its local file. Used both
  /// for "remove downloaded" and "cancel in-progress".
  Future<void> remove(String key) async {
    _tokens.remove(key)?.cancel('removed');
    final repo = ref.read(downloadsRepositoryProvider);
    await ref.read(downloadServiceProvider).deleteFile(byKey(key)?.filePath);
    await repo.remove(key);
    if (!ref.mounted) return;
    state = [
      for (final it in state)
        if (it.key != key) it,
    ];
    // La fila può essere ferma per colpa di quello appena tolto.
    unawaited(_pump());
  }

  /// Uno alla volta, dal primo messo in coda (i nuovi entrano in cima
  /// all'elenco): una stagione si scarica nell'ordine delle puntate.
  ///
  /// ⚠️ Se il pannello rifiuta, o manca la rete o lo spazio, ci si ferma: gli
  /// altri restano «in coda» e ripartono con «Riprova». Prima venti puntate
  /// diventavano venti richieste respinte in un decimo di secondo.
  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (ref.mounted) {
        final next =
            state.where((it) => it.status == DownloadStatus.queued).lastOrNull;
        if (next == null || !await _run(next)) break;
      }
    } finally {
      _pumping = false;
    }
  }

  /// Falso se è inutile provare con i prossimi.
  Future<bool> _run(DownloadItem item) async {
    final service = ref.read(downloadServiceProvider);
    final repo = ref.read(downloadsRepositoryProvider);
    final token = _tokens[item.key] = CancelToken();
    var received = 0;
    var total = 0;
    var lastUi = DateTime.now();
    var lastPersist = lastUi;
    String? path;
    try {
      path = await service.filePathFor(item.key, item.containerExtension);
      await _update(
        item.key,
        (it) => it.copyWith(
            status: DownloadStatus.downloading, filePath: path, error: null),
      );
      if (!ref.mounted) return false;
      // L'indirizzo salvato può essere di prima di una modifica alla playlist.
      final source = item.isFromCurrentPlaylist
          ? await ref.read(xtreamSessionProvider.future).catchError((_) => null)
          : null;
      await service.download(
        url: currentStreamUrl(source,
            stored: item.remoteUrl, vodId: item.vodId, episodeId: item.episodeId),
        savePath: path,
        cancelToken: token,
        onProgress: (got, of) {
          received = got;
          if (of > 0) total = of;
          final current = ref.mounted ? byKey(item.key) : null;
          if (current == null) return;
          final updated = current.copyWith(received: got, total: of > 0 ? of : null);
          final now = DateTime.now();
          // Throttle UI rebuilds (dio fires this very often) and disk writes.
          if (now.difference(lastUi) > const Duration(milliseconds: 300)) {
            lastUi = now;
            _replaceInState(updated);
          }
          if (now.difference(lastPersist) > const Duration(seconds: 5)) {
            lastPersist = now;
            unawaited(repo.save(updated));
          }
        },
      );
      // Pin the final byte counts: the last progress tick may have been
      // throttled out of state, which would show "0 MB" on a fast download.
      await _update(
        item.key,
        (it) => it.copyWith(
          status: DownloadStatus.completed,
          received: received,
          total: total > 0 ? total : received,
        ),
      );
      return true;
    } catch (e) {
      if (token.isCancelled) {
        // Tolto dall'elenco: resta da buttare il pezzo già scritto.
        await service.deleteFile(path);
        return true;
      }
      final failure = downloadFailure(e);
      await _update(
        item.key,
        (it) => it.copyWith(status: DownloadStatus.failed, error: failure.text),
      );
      return !failure.stop;
    } finally {
      _tokens.remove(item.key);
    }
  }

  /// Cambia una voce, se nel frattempo non è stata tolta.
  Future<void> _update(String key, DownloadItem Function(DownloadItem) change) async {
    final current = ref.mounted ? byKey(key) : null;
    if (current != null) await _upsert(change(current));
  }

  /// In-memory only (progress ticks): swap the item without touching disk.
  void _replaceInState(DownloadItem item) {
    state = [
      for (final it in state)
        if (it.key == item.key) item else it,
    ];
  }

  /// Updates state and persists (used for status transitions).
  Future<void> _upsert(DownloadItem item) async {
    if (byKey(item.key) == null) {
      state = [item, ...state];
    } else {
      _replaceInState(item);
    }
    await ref.read(downloadsRepositoryProvider).save(item);
  }
}

final downloadsProvider =
    NotifierProvider<DownloadsNotifier, List<DownloadItem>>(DownloadsNotifier.new);

/// Quelli da mostrare adesso, e quanti ne copre il PIN degli adulti.
///
/// ⚠️ Qui non sapere vuol dire **mostrare**, al contrario che altrove: senza
/// rete il catalogo non risponde, e un film scaricato per il viaggio non deve
/// sparire proprio in viaggio.
final visibleDownloadsProvider =
    Provider<({List<DownloadItem> items, int hidden})>((ref) {
  final all = ref.watch(downloadsProvider);
  if (!ref.watch(adultLockProvider).locked) return (items: all, hidden: 0);
  final profile = ref.watch(selectedProfileIdProvider) ?? '';
  bool adult(DownloadItem d) =>
      d.adult ??
      d.isFromCurrentPlaylist &&
          (AdultMemory.verdetto(
                profile,
                d.type == DownloadType.vod ? AdultMemory.vod : AdultMemory.series,
                d.vodId ?? d.seriesId ?? '',
              ) ??
              false);
  final items = all.where((d) => !adult(d)).toList();
  return (items: items, hidden: all.length - items.length);
});
