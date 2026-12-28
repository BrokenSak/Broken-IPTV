import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/data/services/sync_service.dart';
import 'package:broken_iptv/state/sync_providers.dart';

/// **"Attiva" deve voler dire che funziona**, non che c'è un codice salvato.
class _ServizioRotto extends SyncService {
  @override
  Future<SyncSnapshot?> fetch({required String endpoint, required String code, String? known}) async =>
      throw const SocketException('niente rete');
}

void main() {
  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('broken_iptv_sync_truth');
    await StorageService.init(testPath: dir.path);
  });

  setUp(() => StorageService.prefsBox.clear());

  test('la regola (pura)', () {
    final ieri = DateTime(2026, 8, 11);
    SyncTruth truth(bool hasCode, SyncOutcome outcome, DateTime? at) =>
        syncTruth(hasCode: hasCode, outcome: outcome, lastSyncAt: at);

    expect(truth(false, SyncOutcome.mai, null), SyncTruth.spenta);
    expect(truth(true, SyncOutcome.mai, null), SyncTruth.maiRiuscita,
        reason: 'un codice in tasca non basta');
    expect(truth(true, SyncOutcome.fallita, ieri), SyncTruth.nonRiuscita);
    expect(truth(true, SyncOutcome.ok, ieri), SyncTruth.attiva);
  });

  test('una caduta di rete NON butta il codice, ma non la dice attiva', () async {
    final container = ProviderContainer(
        overrides: [syncServiceProvider.overrideWithValue(_ServizioRotto())]);
    addTearDown(container.dispose);
    container.read(syncProvider.notifier).setCode('ABCDEFGHJKLM');

    await container.read(syncProvider.notifier).syncNow();

    final state = container.read(syncProvider);
    expect(state.code, 'ABCDEFGHJKLM', reason: 'la rete torna, il codice serve ancora');
    expect(state.truth, SyncTruth.maiRiuscita);
    expect(state.error, isNotNull);
  });

  test('un esito salvato da una versione vecchia non rompe l\'avvio', () async {
    await StorageService.prefsBox.put('sync_last_outcome', 'rifiutata');
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(syncProvider).truth, SyncTruth.spenta);
  });
}
