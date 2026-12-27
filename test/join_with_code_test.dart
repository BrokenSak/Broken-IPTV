import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/data/services/sync_service.dart';
import 'package:broken_iptv/presentation/screens/profiles/profiles_screen.dart';
import 'package:broken_iptv/state/profile_providers.dart';
import 'package:broken_iptv/state/sync_providers.dart';
import 'package:broken_iptv/state/update_providers.dart';

import 'profile_flow_test.dart' show FakeSecureCredentialsService;

class _Vuoto extends SyncService {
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
  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('broken_iptv_join');
    await StorageService.init(testPath: dir.path);
  });

  testWidgets('codice sbagliato: lo dice e non resta collegato al vuoto', (tester) async {
    final container = ProviderContainer(overrides: [
      secureCredentialsServiceProvider.overrideWithValue(FakeSecureCredentialsService()),
      syncServiceProvider.overrideWithValue(_Vuoto()),
      updateCheckProvider.overrideWith((ref) async => null),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: ProfilesScreen()),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Ho un codice di sincronizzazione'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'abcdefghjklm');
    await tester.tap(find.text('Collega'));
    await tester.pumpAndSettle();

    expect(find.textContaining('non c\'è nessuna playlist'), findsOneWidget);
    expect(container.read(syncProvider).enabled, isFalse);
  });
}
