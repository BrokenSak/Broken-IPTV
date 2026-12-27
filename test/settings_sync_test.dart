import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/data/services/sync_merge.dart';
import 'package:broken_iptv/data/services/sync_service.dart';
import 'package:broken_iptv/presentation/screens/settings/settings_screen.dart';
import 'package:broken_iptv/state/live_providers.dart';
import 'package:broken_iptv/state/profile_providers.dart';
import 'package:broken_iptv/state/sync_providers.dart';

import 'profile_flow_test.dart' show FakeSecureCredentialsService;

/// La sincronizzazione si accende da Impostazioni, senza chiedere a nessuno.
class _FermoService extends SyncService {
  @override
  Future<SyncSnapshot?> fetch({required String endpoint, required String code}) async => null;

  @override
  Future<void> push({
    required String endpoint,
    required String code,
    required Map<String, dynamic> blob,
    required String? etag,
  }) async {}
}

void main() {
  late ProviderContainer container;

  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('broken_iptv_settings_sync');
    await StorageService.init(testPath: dir.path);
  });

  Future<void> open(WidgetTester tester) async {
    // Niente `await` sulle scritture Hive: il test prima può averne lasciate in
    // coda sotto l'orologio finto, e aspettarle non torna mai. In memoria hanno
    // effetto subito.
    for (final key in StorageService.prefsBox.keys.toList()) {
      unawaited(StorageService.prefsBox.delete(key));
    }
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    container = ProviderContainer(overrides: [
      secureCredentialsServiceProvider
          .overrideWithValue(FakeSecureCredentialsService()),
      syncServiceProvider.overrideWithValue(_FermoService()),
      accountInfoProvider.overrideWith((ref) async => null),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: SettingsScreen()),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('si attiva da sola e mostra il codice per gli altri', (tester) async {
    await open(tester);
    expect(find.text('Non attiva'), findsOneWidget);

    await tester.tap(find.text('Attiva su questo dispositivo'));
    await tester.pumpAndSettle();

    final code = container.read(syncProvider).code!;
    expect(find.text(formatSyncCode(code)), findsOneWidget);
    expect(find.text('Attiva'), findsOneWidget);

    await tester.tap(find.text('Disattiva su questo dispositivo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Disattiva'));
    await tester.pumpAndSettle();
    expect(container.read(syncProvider).code, isNull);
  });

  testWidgets('ho già un codice: si digita, e uno incompleto non passa', (tester) async {
    await open(tester);
    await tester.tap(find.text('Ho già un codice'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField), 'abcd');
    await tester.tap(find.text('Collega'));
    await tester.pumpAndSettle();
    expect(find.text('Servono 12 caratteri'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), 'abcdefghjklm');
    await tester.tap(find.text('Collega'));
    await tester.pumpAndSettle();
    expect(container.read(syncProvider).code, 'ABCDEFGHJKLM');
    expect(container.read(syncProvider).truth, SyncTruth.attiva);
  });
}
