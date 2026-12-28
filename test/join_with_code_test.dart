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

class _Server extends SyncService {
  Map<String, dynamic>? blob;
  bool offline = false;
  int pushes = 0;

  @override
  Future<SyncSnapshot?> fetch({
    required String endpoint,
    required String code,
    String? known,
  }) async {
    if (offline) throw const SocketException('niente rete');
    return blob == null ? null : SyncSnapshot(blob: blob!, etag: '"1"');
  }

  @override
  Future<void> push({
    required String endpoint,
    required String code,
    required Map<String, dynamic> blob,
    required String? etag,
  }) async => pushes++;
}

void main() {
  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('broken_iptv_join');
    await StorageService.init(testPath: dir.path);
  });

  // Cosa trova chi scrive il codice, cosa legge.
  for (final (caso, prepara, testo) in [
    ('sbagliato di una lettera', (_Server s) {}, 'Nessun dispositivo usa questo codice'),
    ('senza rete', (_Server s) => s.offline = true, 'Non riesco a collegarmi'),
    (
      'giusto ma senza playlist',
      (_Server s) => s.blob = {'v': 1, 'favorites': <String, dynamic>{}},
      'ancora nessuna playlist',
    ),
  ]) {
    testWidgets('codice $caso: lo dice e non resta collegato al vuoto', (tester) async {
      final server = _Server();
      prepara(server);
      final container = ProviderContainer(
        overrides: [
          secureCredentialsServiceProvider.overrideWithValue(
            FakeSecureCredentialsService(),
          ),
          syncServiceProvider.overrideWithValue(server),
          updateCheckProvider.overrideWith((ref) async => null),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: ProfilesScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ho un codice di sincronizzazione'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'abcdefghjklm');
      await tester.tap(find.text('Collega'));
      await tester.pumpAndSettle();

      expect(find.textContaining(testo), findsOneWidget);
      expect(container.read(syncProvider).enabled, isFalse);
      if (server.blob == null) expect(server.pushes, 0);
    });
  }
}
