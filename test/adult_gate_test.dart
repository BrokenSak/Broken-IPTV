import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/core/adult_filter.dart';
import 'package:broken_iptv/core/theme/app_theme.dart';
import 'package:broken_iptv/data/models/vod_item.dart';
import 'package:broken_iptv/data/models/watch_progress.dart';
import 'package:broken_iptv/data/models/xtream_category.dart';
import 'package:broken_iptv/data/repositories/vod_repository.dart';
import 'package:broken_iptv/data/services/adult_memory.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/data/services/xtream_session.dart';
import 'package:broken_iptv/presentation/screens/vod/vod_screen.dart';
import 'package:broken_iptv/state/adult_gate.dart';
import 'package:broken_iptv/state/vod_providers.dart';

/// Il catalogo risponde con calma, come nella vita vera: le categorie subito
/// (la schermata si disegna), l'elenco completo — quello da cui si ricava chi
/// è porno — dopo qualche secondo.
class SlowVodRepository extends VodRepository {
  SlowVodRepository(this.ritardo)
      : super(XtreamSession(host: 'http://fake-host', username: 'u', password: 'p'));

  final Duration ritardo;

  @override
  Future<List<XtreamCategory>> getCategories() async => const [
        XtreamCategory(id: '1', name: 'Azione'),
        XtreamCategory(id: '99', name: 'XXX ITALIA'),
      ];

  @override
  Future<List<VodItem>> getItems(String categoryId) async =>
      (await getAllItems()).where((v) => v.categoryId == categoryId).toList();

  @override
  Future<List<VodItem>> getAllItems() async {
    await Future.delayed(ritardo);
    return const [
      VodItem(streamId: '10', name: 'Film Normale', categoryId: '1'),
      VodItem(streamId: '77', name: 'Film Porno', categoryId: '99'),
    ];
  }
}

/// Le categorie arrivano, l'elenco completo no: rete giù, pannello fermo.
class BrokenVodRepository extends VodRepository {
  BrokenVodRepository()
      : super(XtreamSession(host: 'http://fake-host', username: 'u', password: 'p'));

  @override
  Future<List<XtreamCategory>> getCategories() async => const [
        XtreamCategory(id: '1', name: 'Azione'),
        XtreamCategory(id: '99', name: 'XXX ITALIA'),
      ];

  @override
  Future<List<VodItem>> getItems(String categoryId) async => throw Exception('niente rete');

  @override
  Future<List<VodItem>> getAllItems() async => throw Exception('niente rete');
}

WatchProgress _aMeta(String vodId, String name) => WatchProgress(
      kind: WatchKind.vod,
      vodId: vodId,
      seriesId: null,
      episodeId: null,
      episodeLabel: null,
      name: name,
      imageUrl: null,
      url: 'http://fake-host/movie/u/p/$vodId.mkv',
      positionMs: 600000,
      durationMs: 3600000,
      updatedAt: 1000,
    );

void main() {
  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('broken_iptv_adult');
    await StorageService.init(testPath: dir.path);
  });

  setUp(() async {
    // ⚠️ Niente `await` su questo box dopo un testWidgets: una scrittura
    // partita dentro il tempo finto non arriva mai al disco e resta a tenere
    // occupato il box, così il test dopo si pianta qui per sempre. AdultMemory
    // tiene tutto anche in memoria apposta: azzerarla non richiede attese.
    AdultMemory.azzera();
    await StorageService.watchProgressBox.clear();
  });

  group('la regola', () {
    test('quello che dice il catalogo vince su quello che ricordavamo', () {
      expect(mostraItemSalvato(ricordato: true, nelCatalogo: false), isTrue);
      expect(mostraItemSalvato(ricordato: false, nelCatalogo: true), isFalse);
    });

    test('senza catalogo vale quello che ricordiamo', () {
      expect(mostraItemSalvato(ricordato: false, nelCatalogo: null), isTrue);
      expect(mostraItemSalvato(ricordato: true, nelCatalogo: null), isFalse);
    });

    test('non sapere vuol dire NASCONDERE', () {
      // Il cuore di tutto: prima questo caso rispondeva "mostra", ed è il
      // motivo per cui i porno restavano in Continua a guardare per qualche
      // secondo prima di sparire.
      expect(mostraItemSalvato(ricordato: null, nelCatalogo: null), isFalse);
    });
  });

  group('il cancello', () {
    test('mentre il catalogo tace un titolo mai visto resta fuori', () {
      const cancello = AdultGate(tipo: AdultMemory.vod, catalogo: null);
      expect(cancello.ammette('77'), isFalse);
      expect(cancello.incerto('77'), isTrue);
    });

    test('quando il catalogo parla il verdetto resta scritto', () {
      const conCatalogo = AdultGate(tipo: AdultMemory.vod, catalogo: {'77': true, '10': false});
      expect(conCatalogo.ammette('77'), isFalse);
      expect(conCatalogo.ammette('10'), isTrue);

      // Avvio successivo: il catalogo non ha ancora risposto, ma ce lo
      // ricordiamo — il film normale si vede subito, il porno no.
      const senzaCatalogo = AdultGate(tipo: AdultMemory.vod, catalogo: null);
      expect(senzaCatalogo.ammette('10'), isTrue);
      expect(senzaCatalogo.ammette('77'), isFalse);
      expect(senzaCatalogo.incerto('10'), isFalse);
    });

    test('quello che sappiamo vale solo per la playlist di allora', () {
      // Lo stesso numero è un film diverso su un pannello diverso: quello che
      // ha detto la playlist A non assolve niente sulla playlist B.
      const AdultGate(tipo: AdultMemory.vod, catalogo: {'9': false}, profilo: 'A').ammette('9');
      expect(AdultMemory.verdetto('A', AdultMemory.vod, '9'), isFalse);
      expect(AdultMemory.verdetto('B', AdultMemory.vod, '9'), isNull);
      expect(
        const AdultGate(tipo: AdultMemory.vod, catalogo: null, profilo: 'B').ammette('9'),
        isFalse,
      );
    });

    test('ogni tipo ha la sua memoria', () {
      const AdultGate(tipo: AdultMemory.vod, catalogo: {'5': true}).ammette('5');
      expect(AdultMemory.verdetto('', AdultMemory.vod, '5'), isTrue);
      // Stesso id, ma è una serie: non ne sappiamo niente.
      expect(AdultMemory.verdetto('', AdultMemory.series, '5'), isNull);
      expect(
        const AdultGate(tipo: AdultMemory.series, catalogo: null).ammette('5'),
        isFalse,
      );
    });
  });

  testWidgets('Continua a guardare non mostra MAI il porno, nemmeno per un attimo',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      final box = StorageService.watchProgressBox;
      await box.put('vod:10', _aMeta('10', 'Film Normale').toMap());
      await box.put('vod:77', _aMeta('77', 'Film Porno').toMap());
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vodRepositoryProvider.overrideWith(
            (ref) async => SlowVodRepository(const Duration(seconds: 3)),
          ),
        ],
        child: MaterialApp(theme: AppTheme.dark, home: const VodScreen()),
      ),
    );

    // Tutta la finestra in cui il catalogo sta ancora arrivando, fotogramma
    // per fotogramma: è lì che prima comparivano le miniature porno.
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Film Porno'), findsNothing,
          reason: 'porno a schermo dopo ${(i + 1) * 100} ms');
    }

    // Catalogo arrivato: il film normale c'è, il porno no.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Film Normale'), findsOneWidget);
    expect(find.text('Film Porno'), findsNothing);
  });

  testWidgets('al riavvio i film già classificati si vedono subito',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      await StorageService.watchProgressBox.put('vod:10', _aMeta('10', 'Film Normale').toMap());
      await StorageService.watchProgressBox.put('vod:77', _aMeta('77', 'Film Porno').toMap());
      AdultMemory.annota('', AdultMemory.vod, '10', false);
      AdultMemory.annota('', AdultMemory.vod, '77', true);
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vodRepositoryProvider.overrideWith(
            (ref) async => SlowVodRepository(const Duration(seconds: 3)),
          ),
        ],
        child: MaterialApp(theme: AppTheme.dark, home: const VodScreen()),
      ),
    );
    // Due fotogrammi, niente rete: quello che sapevamo basta.
    await tester.pump();
    await tester.pump();
    expect(find.text('Film Normale'), findsOneWidget);
    expect(find.text('Film Porno'), findsNothing);

    // Poi il catalogo arriva davvero: lo si lascia atterrare (se no resta un
    // timer appeso) e la risposta non cambia.
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(find.text('Film Normale'), findsOneWidget);
    expect(find.text('Film Porno'), findsNothing);
  });

  testWidgets('senza rete non si tira a indovinare: si dice che manca la lista',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      await StorageService.watchProgressBox.put('vod:77', _aMeta('77', 'Film Porno').toMap());
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vodRepositoryProvider.overrideWith((ref) async => BrokenVodRepository()),
        ],
        child: MaterialApp(theme: AppTheme.dark, home: const VodScreen()),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    expect(find.text('Film Porno'), findsNothing);
    // E nemmeno una rotellina che gira all'infinito.
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('Non riesco a leggere la lista'), findsOneWidget);
  });
}
