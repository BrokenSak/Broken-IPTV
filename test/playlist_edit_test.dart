import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:broken_iptv/data/models/xtream_profile.dart';
import 'package:broken_iptv/data/services/catalog_cache.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/presentation/screens/profiles/add_profile_screen.dart';
import 'package:broken_iptv/presentation/screens/settings/settings_screen.dart';
import 'package:broken_iptv/state/live_providers.dart';
import 'package:broken_iptv/state/profile_providers.dart';

import 'profile_flow_test.dart' show FakeSecureCredentialsService;

/// Senza pannello, un indirizzo o una password cambiati si correggono da qui.
void main() {
  final credentials = FakeSecureCredentialsService();
  const profile = XtreamProfile(
      id: 'p1', name: 'Casa', host: 'http://vecchio.tv:8080', username: 'mario');

  // Scritture Hive qui e non nel test: sotto l'orologio finto non tornano mai.
  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('broken_iptv_edit');
    await StorageService.init(testPath: dir.path);
    await StorageService.profilesBox.put(profile.id, profile.toMap());
    await CatalogCache.of('p1').put('x', [1]);
    await credentials.savePassword(profile.id, 'segreta');
  });

  testWidgets('campi compilati, password tenuta se vuota, cataloghi rifatti',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(overrides: [
      secureCredentialsServiceProvider.overrideWithValue(credentials),
      accountInfoProvider.overrideWith((ref) async => null),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: GoRouter(initialLocation: '/settings', routes: [
          GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
          GoRoute(
              path: '/profiles/add',
              builder: (_, state) =>
                  AddProfileScreen(profileId: state.uri.queryParameters['id'])),
          GoRoute(path: '/home', builder: (_, _) => const Text('CASA')),
        ]),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('mario'), findsOneWidget);
    expect(find.textContaining('vecchio.tv'), findsNothing,
        reason: 'l\'indirizzo non si mostra in Impostazioni');

    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    expect(find.text('http://vecchio.tv:8080'), findsOneWidget);
    expect(find.text('segreta'), findsNothing);

    await tester.enterText(find.widgetWithText(TextFormField, 'Link'), 'nuovo.tv:8080');
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(ElevatedButton, 'Salva'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    expect(find.text('CASA'), findsOneWidget);
    final saved = container.read(profilesProvider).single;
    expect(saved.id, 'p1');
    expect(saved.host, 'http://nuovo.tv:8080');
    expect(await credentials.getPassword('p1'), 'segreta');
    expect(StorageService.catalogs.existsSync(), isFalse,
        reason: 'i cataloghi del vecchio indirizzo non devono restare');
  });
}
