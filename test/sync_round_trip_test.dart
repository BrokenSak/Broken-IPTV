import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/core/playback_activity.dart';
import 'package:broken_iptv/data/models/watch_progress.dart';
import 'package:broken_iptv/data/repositories/watch_progress_repository.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/data/services/sync_service.dart';
import 'package:broken_iptv/data/services/sync_tombstones.dart';
import 'package:broken_iptv/state/sync_providers.dart';

/// Un server in memoria con le stesse regole di versione di quello vero.
class _Server extends SyncService {
  Map<String, dynamic>? blob;
  Map<String, dynamic>? legacy;
  int version = 0;
  int fetches = 0, pushes = 0, legacyReads = 0;

  /// Eseguito fra la lettura e la scrittura del dispositivo.
  void Function()? afterFetch;

  void writtenByAnother(Map<String, dynamic> next) {
    blob = next;
    version++;
  }

  @override
  Future<SyncSnapshot?> fetch({required String endpoint, required String code, String? known}) async {
    fetches++;
    final snapshot = blob == null ? null : SyncSnapshot(blob: blob!, etag: '"$version"');
    final hook = afterFetch;
    afterFetch = null;
    hook?.call();
    return snapshot;
  }

  @override
  Future<Map<String, dynamic>?> fetchLegacy(
      {required String endpoint, required String code}) async {
    legacyReads++;
    return legacy;
  }

  @override
  Future<void> push({
    required String endpoint,
    required String code,
    required Map<String, dynamic> blob,
    required String? etag,
  }) async {
    if (etag != (this.blob == null ? null : '"$version"')) throw const SyncConflictException();
    pushes++;
    this.blob = (jsonDecode(jsonEncode(blob)) as Map).cast<String, dynamic>();
    version++;
  }
}

WatchProgress _film(String id, int positionMs, int at) => WatchProgress(
      kind: WatchKind.vod,
      vodId: id,
      seriesId: null,
      episodeId: null,
      episodeLabel: null,
      name: 'Film $id',
      imageUrl: null,
      url: 'http://h/$id.mkv',
      positionMs: positionMs,
      durationMs: 7200000,
      updatedAt: at,
    );

Map<String, dynamic> _blobWith(List<WatchProgress> items) => {
      'v': 1,
      'favorites': <String, dynamic>{},
      'progress': {for (final p in items) p.key: p.toMap()},
    };

void main() {
  final repo = WatchProgressRepository();
  final now = DateTime.now().millisecondsSinceEpoch;
  late _Server server;
  late ProviderContainer container;
  SyncNotifier sync() => container.read(syncProvider.notifier);

  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('broken_iptv_round_trip');
    await StorageService.init(testPath: dir.path);
  });

  setUp(() async {
    await StorageService.prefsBox.clear();
    await StorageService.watchProgressBox.clear();
    await StorageService.favoritesBox.clear();
    await StorageService.tombstonesBox.clear();
    server = _Server();
    container =
        ProviderContainer(overrides: [syncServiceProvider.overrideWithValue(server)]);
    addTearDown(container.dispose);
  });

  test('il primo dispositivo carica, senza passare dal vecchio formato', () async {
    await repo.save(_film('1', 60000, now));
    sync().createCode();
    await sync().syncNow();

    expect(container.read(syncProvider).truth, SyncTruth.attiva);
    expect((server.blob!['progress'] as Map).keys, ['vod:1']);
    expect(server.legacyReads, 0, reason: 'quell\'indirizzo contiene il codice in chiaro');
  });

  test('due dispositivi insieme: nessuno dei due perde qualcosa', () async {
    server.writtenByAnother(_blobWith([]));
    await repo.save(_film('mio', 60000, now));
    sync().setCode('ABCDEFGHJKLM');
    server.afterFetch =
        () => server.writtenByAnother(_blobWith([_film('suo', 90000, now)]));

    await sync().syncNow();

    expect((server.blob!['progress'] as Map).keys, unorderedEquals(['vod:mio', 'vod:suo']));
    expect(repo.get('vod:suo')!.positionMs, 90000);
    expect(server.pushes, 1);
  });

  test('ciò che guardi mentre la sincronizzazione è in volo non torna indietro',
      () async {
    server.writtenByAnother(_blobWith([_film('1', 60000, now - 5000)]));
    sync().setCode('ABCDEFGHJKLM');
    server.afterFetch = () => repo.save(_film('1', 600000, now));

    await sync().syncNow();

    expect(repo.get('vod:1')!.positionMs, 600000);
    expect(((server.blob!['progress'] as Map)['vod:1'] as Map)['positionMs'], 600000);
  });

  test('una rimozione arriva dall\'altro dispositivo', () async {
    await repo.save(_film('1', 60000, now - 5000));
    server.writtenByAnother({
      'v': 1,
      'favorites': <String, dynamic>{},
      'progress': {
        'vod:1': {'deleted': true, 'updatedAt': now},
      },
    });
    sync().setCode('ABCDEFGHJKLM');
    await sync().syncNow();

    expect(repo.get('vod:1'), isNull);
    expect(SyncTombstones.at(SyncTombstones.progress, 'vod:1'), now);
  });

  test('chi sincronizzava già si porta dietro i dati vecchi, una volta', () async {
    // Come lascia le cose la versione precedente: codice sì, formato nuovo no.
    await StorageService.prefsBox.put('sync_code', 'ABCDEFGHJKLM');
    server.legacy = _blobWith([_film('vecchio', 60000, now)]);

    await sync().syncNow();
    expect(repo.get('vod:vecchio'), isNotNull);
    expect((server.blob!['progress'] as Map).keys, ['vod:vecchio']);

    server.blob = null;
    await sync().syncNow();
    expect(server.legacyReads, 1);
  });

  test('server svuotato: il primo che torna ricarica tutto', () async {
    await repo.save(_film('1', 60000, now));
    sync().createCode();
    await sync().syncNow();
    server.blob = null;
    await sync().syncNow();
    expect((server.blob!['progress'] as Map).keys, ['vod:1']);
  });

  test('tornando nell\'app arriva ciò che hai visto altrove', () async {
    sync().setCode('ABCDEFGHJKLM');
    server.writtenByAnother(_blobWith([_film('1', 60000, now)]));
    await sync().syncOnResume();
    expect(repo.get('vod:1'), isNotNull);

    await sync().syncOnResume();
    expect(server.fetches, 1, reason: 'due rientri ravvicinati = una richiesta');

    // Il rientro non deve mangiarsi l'invio di ciò che aggiungi subito dopo.
    await repo.save(_film('2', 60000, now));
    await sync().syncIfChanged();
    expect((server.blob!['progress'] as Map).keys, contains('vod:2'));
  });

  test('al rientro non si tocca la rete se è spenta o se sta riproducendo', () {
    bool go({bool enabled = true, bool running = false, bool playing = false, Duration? since}) =>
        shouldSyncOnResume(
            enabled: enabled, running: running, playing: playing, sinceLastSync: since);
    expect(go(), isTrue);
    expect(go(since: const Duration(minutes: 5)), isTrue);
    expect(go(since: const Duration(seconds: 5)), isFalse);
    expect(go(enabled: false), isFalse);
    expect(go(running: true), isFalse);
    expect(go(playing: true), isFalse);
    expect(PlaybackActivity.active, isFalse);
  });

  test('spegnerla mentre è in volo non la riaccende e non scrive', () async {
    await repo.save(_film('1', 60000, now));
    sync().createCode();
    server.afterFetch = () => sync().disable();
    await sync().syncNow();
    final state = container.read(syncProvider);
    expect(state.truth, SyncTruth.spenta);
    expect(state.running, isFalse);
    expect(server.pushes, 0);
    expect(repo.get('vod:1'), isNotNull);
  });
}
