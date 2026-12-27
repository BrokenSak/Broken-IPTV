import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/core/adult_pin.dart';
import 'package:broken_iptv/data/models/channel.dart';
import 'package:broken_iptv/data/models/vod_item.dart';
import 'package:broken_iptv/data/models/xtream_category.dart';
import 'package:broken_iptv/data/services/device_mode_service.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/core/ui_mode.dart';
import 'package:broken_iptv/presentation/common/catalog_scaffold.dart';
import 'package:broken_iptv/state/adult_lock_provider.dart';
import 'package:broken_iptv/state/live_providers.dart';
import 'package:broken_iptv/state/search_providers.dart';
import 'package:broken_iptv/state/series_providers.dart';
import 'package:broken_iptv/state/vod_providers.dart';

const _cats = [
  XtreamCategory(id: '1', name: 'Azione'),
  XtreamCategory(id: '2', name: 'XXX'),
];

void main() {
  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('broken_iptv_adult_lock');
    await StorageService.init(testPath: dir.path);
  });

  setUp(() {
    StorageService.prefsBox.delete('adult_pin');
    debugDeviceModeOverride = DeviceMode.tv;
  });
  tearDown(() => debugDeviceModeOverride = null);

  test('il PIN non si salva in chiaro, e si riconosce', () {
    final a = hashPin('1234'), b = hashPin('1234');
    expect(a, isNot(contains('1234')));
    expect(a, isNot(b), reason: 'due dispositivi con lo stesso PIN non si somigliano');
    expect(verifyPin('1234', a), isTrue);
    expect(verifyPin('1235', a), isFalse);
  });

  test('dopo cinque errori si aspetta', () {
    final attempts = PinAttempts();
    final now = DateTime(2026);
    for (var i = 0; i < 4; i++) {
      attempts.failed(now);
    }
    expect(attempts.waiting(now), isNull);
    attempts.failed(now);
    expect(attempts.waiting(now), PinAttempts.pause);
    expect(attempts.waiting(now.add(PinAttempts.pause)), isNull);
  });

  test('sbloccato vale finché non si esce dall\'app', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final lock = c.read(adultLockProvider.notifier);
    expect(c.read(adultLockProvider).locked, isFalse, reason: 'senza PIN è come prima');
    lock.setPin('1234');
    expect(c.read(adultLockProvider).locked, isTrue);
    expect(lock.unlock('0000'), isFalse);
    expect(lock.unlock('1234'), isTrue);
    expect(c.read(adultLockProvider).locked, isFalse);
    lock.lock();
    expect(c.read(adultLockProvider).locked, isTrue);
  });

  test('la ricerca non è una porta sul retro', () async {
    final c = ProviderContainer(overrides: [
      liveRepositoryProvider.overrideWith((ref) async => null),
      vodRepositoryProvider.overrideWith((ref) async => null),
      seriesRepositoryProvider.overrideWith((ref) async => null),
      liveCategoriesProvider.overrideWith((ref) async => _cats),
      vodCategoriesProvider.overrideWith((ref) async => _cats),
      seriesCategoriesProvider.overrideWith((ref) async => _cats),
      allChannelsProvider.overrideWith((ref) async => const <Channel>[]),
      allVodProvider.overrideWith((ref) async => const <VodItem>[]),
    ]);
    addTearDown(c.dispose);
    await c.read(vodCategoriesProvider.future);
    expect(c.read(hiddenVodCategoriesProvider), {'2'});
    c.read(adultLockProvider.notifier)
      ..setPin('1234')
      ..unlock('1234');
    expect(c.read(hiddenVodCategoriesProvider), isEmpty);
  });

  testWidgets('col telecomando: il gruppo si apre solo col PIN giusto', (tester) async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(adultLockProvider.notifier).setPin('1111');
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        home: Scaffold(
          body: CategorySidebar(
              categories: _cats, selectedId: kFavoritesCategoryId, onSelect: (_) {}),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);

    await tester.tap(find.text('ADULTI'));
    await tester.pumpAndSettle();
    expect(find.text('PIN Adulti'), findsOneWidget);
    expect(find.text('XXX'), findsNothing);

    // Dalla tastiera, sbagliato.
    for (final k in [LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit2]) {
      await tester.sendKeyEvent(k, character: '2');
    }
    await tester.pumpAndSettle();
    expect(find.text('PIN sbagliato.'), findsOneWidget);

    // Col telecomando: si atterra sull'1, OK quattro volte.
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('PIN Adulti'), findsNothing);
    expect(find.text('XXX'), findsOneWidget);
  });
}
