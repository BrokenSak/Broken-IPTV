import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/core/theme/app_theme.dart';
import 'package:broken_iptv/data/models/channel.dart';
import 'package:broken_iptv/data/models/series_item.dart';
import 'package:broken_iptv/data/models/vod_item.dart';
import 'package:broken_iptv/data/models/xtream_category.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/presentation/screens/search/search_screen.dart';
import 'package:broken_iptv/state/adult_lock_provider.dart';
import 'package:broken_iptv/state/live_providers.dart';
import 'package:broken_iptv/state/search_providers.dart';
import 'package:broken_iptv/state/series_providers.dart';
import 'package:broken_iptv/state/vod_providers.dart';

const _categories = [
  XtreamCategory(id: '1', name: 'Generale'),
  XtreamCategory(id: '9', name: 'XXX ADULTI'),
];

/// Conta quante volte si legge il suo nome.
class _Watched extends VodItem {
  _Watched() : super(streamId: '1', name: 'Mai cercato', categoryId: '1');

  int reads = 0;

  @override
  String get name {
    reads++;
    return super.name;
  }
}

void main() {
  var channels = const <Channel>[];
  var movies = const <VodItem>[];
  Object? seriesDown;
  var categories = _categories;

  setUpAll(() async {
    await StorageService.init(testPath: Directory.systemTemp.createTempSync('ricerca').path);
  });
  setUp(() {
    channels = const [
      Channel(streamId: '1', name: 'Ucraina 24', categoryId: '1'),
      Channel(streamId: '2', name: 'IT | RAI 1 HD', categoryId: '1'),
      Channel(streamId: '3', name: 'Первый канал', categoryId: '1'),
      Channel(streamId: '4', name: 'Rai Hot', categoryId: '9'),
    ];
    movies = const [
      VodItem(streamId: '1', name: 'Spider-Man: No Way Home', categoryId: '1'),
      VodItem(streamId: '2', name: 'Perché no?', categoryId: '1'),
      VodItem(streamId: '3', name: "L'uomo ragno", categoryId: '1'),
    ];
    seriesDown = null;
    categories = _categories;
  });

  List<Override> panel() => [
        liveCategoriesProvider.overrideWith((ref) async => categories),
        vodCategoriesProvider.overrideWith((ref) async => categories),
        seriesCategoriesProvider.overrideWith((ref) async => categories),
        allChannelsProvider.overrideWith((ref) async => channels),
        allVodProvider.overrideWith((ref) async => movies),
        allSeriesProvider.overrideWith((ref) async {
          if (seriesDown != null) throw seriesDown!;
          return const <SeriesItem>[];
        }),
      ];

  ProviderContainer open() {
    final c = ProviderContainer(overrides: panel());
    addTearDown(c.dispose);
    return c;
  }

  Future<SearchResults> search(ProviderContainer c, String q) {
    c.listen(searchProvider(q), (_, _) {});
    return c.read(searchProvider(q).future);
  }

  test('non bada a maiuscole, accenti, trattini e apostrofi', () async {
    final c = open();
    for (final (q, id) in [
      ('perche', '2'),
      ('PERCHÉ NO', '2'),
      ('spiderman', '1'),
      ('spider man no way', '1'),
      ('luomo', '3'),
      ("l'uomo", '3'),
    ]) {
      expect((await search(c, q)).movies.map((m) => m.streamId), [id], reason: q);
    }
    expect((await search(c, 'первый')).channels.single.streamId, '3');
    expect((await search(c, ' ?! ')).isEmpty, isTrue);
  });

  test('prima chi ha la parola, poi chi la contiene; gli adulti mai', () async {
    final c = open();
    expect((await search(c, 'rai')).channels.map((x) => x.streamId), ['2', '1']);
    c.listen(channelSearchProvider('rai'), (_, _) {});
    await Future<void>.delayed(Duration.zero);
    expect(c.read(channelSearchProvider('rai')).value?.map((x) => x.streamId), ['2', '1']);

    c.read(adultLockProvider.notifier)
      ..setPin('1234')
      ..unlock('1234');
    expect((await search(c, 'rai')).channels.map((x) => x.streamId), ['2', '4', '1']);
    c.read(adultLockProvider.notifier).removePin();
  });

  test('un catalogo grande, preparato fuori dal thread dell\'interfaccia', () async {
    channels = [
      for (var i = 0; i < 5000; i++) Channel(streamId: '$i', name: 'Canale $i', categoryId: '1'),
      ...channels,
    ];
    final found = (await search(open(), 'canale 4999')).channels;
    expect(found.map((c) => c.streamId), ['4999']);
  });

  test('lettera dopo lettera, l\'indice si prepara una volta sola', () async {
    final film = _Watched();
    movies = [film];
    final c = open();
    for (final q in ['spi', 'spid', 'spide']) {
      final sub = c.listen(searchProvider(q), (_, _) {});
      await c.read(searchProvider(q).future);
      sub.close();
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(film.reads, 1);
  });

  test('senza categorie non si sa cosa è per adulti: non si mostra niente', () async {
    categories = const [];
    final c = open();
    expect((await search(c, 'rai')).isEmpty, isTrue);
    c.listen(channelSearchProvider('rai'), (_, _) {});
    await Future<void>.delayed(Duration.zero);
    expect(c.read(channelSearchProvider('rai')).value, isEmpty);
  });

  test('un catalogo che non risponde non porta via gli altri', () async {
    seriesDown = Exception('giù');
    final c = open();
    final r = await search(c, 'rai');
    expect(r.channels, hasLength(2));
    expect(r.partial, isTrue);
    await expectLater(search(c, 'niente di simile'), throwsException);
  });

  testWidgets('mille canali non seppelliscono i film', (tester) async {
    channels = [
      for (var i = 0; i < 1000; i++) Channel(streamId: '$i', name: 'Spider $i', categoryId: '1'),
    ];
    await tester.pumpWidget(ProviderScope(
      overrides: panel(),
      child: MaterialApp(theme: AppTheme.dark, home: const SearchScreen()),
    ));
    await tester.enterText(find.byType(TextField), 'spider');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    final list = find.descendant(
        of: find.byType(CustomScrollView), matching: find.byType(Scrollable));
    await tester.scrollUntilVisible(find.text('Mostra tutti (1000)'), 200, scrollable: list);
    await tester.scrollUntilVisible(find.text('Spider-Man: No Way Home'), 200, scrollable: list);
    await tester.scrollUntilVisible(find.text('Mostra tutti (1000)'), -200, scrollable: list);
    await tester.tap(find.text('Mostra tutti (1000)'));
    await tester.pumpAndSettle();
    expect(find.text('Spider 20'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Spider 60'), 200, scrollable: list);
  });
}
