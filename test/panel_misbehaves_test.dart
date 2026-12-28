import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/core/playback_activity.dart';
import 'package:broken_iptv/core/theme/app_theme.dart';
import 'package:broken_iptv/data/models/series_item.dart';
import 'package:broken_iptv/data/services/adult_memory.dart';
import 'package:broken_iptv/data/services/catalog_cache.dart';
import 'package:broken_iptv/data/services/epg_store.dart';
import 'package:broken_iptv/data/services/panel_http.dart';
import 'package:broken_iptv/data/services/request_throttle.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/data/services/xtream_session.dart';
import 'package:broken_iptv/presentation/screens/vod/vod_detail_screen.dart';
import 'package:broken_iptv/state/adult_gate.dart';
import 'package:broken_iptv/state/catalog_refresh.dart';
import 'package:broken_iptv/state/live_providers.dart';
import 'package:broken_iptv/state/profile_providers.dart';
import 'package:broken_iptv/state/series_providers.dart';
import 'package:broken_iptv/state/vod_providers.dart';

import 'catalog_cache_test.dart' show agePast;

typedef Guasto = Object Function(RequestOptions o);

/// I pannelli veri rispondono male: per ogni azione una risposta, un codice o
/// un guasto di rete.
class Pannello implements HttpClientAdapter {
  final Map<String, Object> risposte = {};
  final List<String> chiamate = [];
  int quante(String azione) => chiamate.where((c) => c == azione).length;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    final azione = '${o.queryParameters['action'] ?? ''}';
    chiamate.add(azione);
    final r = risposte[azione] ?? '[]';
    if (r is Guasto) throw r(o);
    if (r is int) return ResponseBody.fromString('', r);
    return ResponseBody.fromString(r as String, 200);
  }

  @override
  void close({bool force = false}) {}
}

class _Selezionata extends SelectedProfileIdNotifier {
  @override
  String? build() => 'p';
}

Object giu(RequestOptions o) => DioException.connectionError(
    requestOptions: o, reason: 'refused', error: const SocketException('Connection refused'));

String xmltvOra(DateTime d) {
  final u = d.toUtc();
  String p(int n) => n.toString().padLeft(2, '0');
  return '${u.year}${p(u.month)}${p(u.day)}${p(u.hour)}${p(u.minute)}${p(u.second)} +0000';
}

void main() {
  late Pannello pannello;
  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('broken_iptv_misbehaves');
    await StorageService.init(testPath: dir.path);
  });
  setUp(() async {
    pannello = Pannello();
    if (StorageService.catalogs.existsSync()) StorageService.catalogs.deleteSync(recursive: true);
    await AdultMemory.azzera();
  });
  tearDown(() => PlaybackActivity.active = false);

  XtreamSession sessione({EpgStore? guida, String pw = 'segreta'}) =>
      XtreamSession(
        host: 'http://panel.example.com:8080',
        username: 'mario123',
        password: pw,
        dio: createPanelDio()..httpClientAdapter = pannello,
        cache: CatalogCache.of('p'),
        epgStore: guida,
      );

  ProviderContainer ambiente() {
    final c = ProviderContainer(overrides: [
      selectedProfileIdProvider.overrideWith(_Selezionata.new),
      xtreamSessionProvider.overrideWith((ref) async => sessione()),
    ]);
    addTearDown(c.dispose);
    return c;
  }

  /// Quello che il pannello ha dato ieri, e da allora non si è rinnovato.
  Future<void> diIeri(Map<String, Object> risposte) async {
    pannello.risposte.addAll(risposte);
    final s = sessione();
    await Future.wait([
      s.getLiveCategories(),
      s.getLiveStreams(),
      s.getVodCategories(),
      s.getVodStreams(),
      s.getSeriesCategories(),
      s.getSeries(),
    ]);
    agePast(StorageService.catalogs, const Duration(hours: 25));
    pannello.chiamate.clear();
  }

  final categorie = jsonEncode([
    {'category_id': '9', 'category_name': 'XXX Adulti'},
    {'category_id': '1', 'category_name': 'Azione'},
  ]);
  final film = jsonEncode([
    {'stream_id': 666, 'name': 'Porno', 'category_id': '9'},
    {'stream_id': 7, 'name': 'Dune', 'category_id': '1'},
  ]);

  for (final (nome, cat, lista) in [
    ('una pagina HTML', categorie, '<html><body>Too many connections</body></html>'),
    ('un elenco tagliato a metà', categorie, film.substring(0, film.length - 25)),
    ('niente', categorie, ''),
    ('un elenco vuoto', categorie, '[]'),
    ('categorie vuote', '[]', film),
  ]) {
    test('se arriva $nome il porno resta nascosto, e resta scritto che lo è', () async {
      AdultMemory.annota('p', AdultMemory.vod, '666', true);
      pannello.risposte['get_vod_categories'] = cat;
      pannello.risposte['get_vod_streams'] = lista;
      final c = ambiente();
      c.listen(vodGateProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(c.read(vodGateProvider).ammette('666'), isFalse);
      expect(c.read(vodGateProvider).incerto('mai visto'), isTrue);
      expect(StorageService.adultBox.get('p|vod:666'), isTrue);
    });
  }

  test('una pagina di blocco al posto dell elenco è un errore, non zero canali', () async {
    for (final corpo in ['<html></html>', '{"user_info":{"auth":0}}', '']) {
      pannello.risposte['get_live_streams'] = corpo;
      pannello.risposte['get_vod_streams'] = corpo;
      pannello.risposte['get_series'] = corpo;
      await expectLater(sessione().getLiveStreams(), throwsA(isA<XtreamSessionException>()));
      await expectLater(sessione().getVodStreams(), throwsA(isA<XtreamSessionException>()));
      await expectLater(sessione().getSeries(), throwsA(isA<XtreamSessionException>()));
    }
  });

  test('un elenco vuoto non prende il posto di quello buono', () async {
    await diIeri({'get_vod_streams': film});
    pannello.risposte['get_vod_streams'] = '[]';
    expect(await sessione().getVodStreams(), hasLength(2));
    agePast(StorageService.catalogs, const Duration(days: 8));
    expect(await sessione().getVodStreams(), isEmpty, reason: 'vuoto da una settimana: è vuoto');
    pannello.risposte['get_vod_streams'] = film;
    expect(await sessione().getVodStreams(), hasLength(2));
    expect(pannello.quante('get_vod_streams'), 3, reason: 'il vuoto non vale 24 ore');
  });

  group('aggiornare col pannello giù', () {
    setUp(() async {
      await diIeri({
        'get_live_categories': jsonEncode([
          {'category_id': '1', 'category_name': 'Sport'}
        ]),
        'get_live_streams': jsonEncode([
          {'stream_id': 1, 'name': 'Rai 1', 'category_id': '1'}
        ]),
        'get_vod_streams': film,
        'get_series': jsonEncode([
          {'series_id': 3, 'name': 'Serie', 'category_id': '1'}
        ]),
      });
      for (final a in ['get_live_categories', 'get_live_streams', 'get_vod_categories',
        'get_vod_streams', 'get_series_categories', 'get_series']) {
        pannello.risposte[a] = giu;
      }
    });

    for (final inSottofondo in [true, false]) {
      test('la lista di ieri resta (in sottofondo: $inSottofondo), ma si dice', () async {
        final c = ambiente();
        final esito =
            await c.read(catalogRefreshProvider).refreshNow(inSottofondo: inSottofondo);
        expect(esito, isNotNull);
        expect(await c.read(allChannelsProvider.future), hasLength(1));
        expect(await c.read(allVodProvider.future), hasLength(2));
        expect(await c.read(allSeriesProvider.future), hasLength(1));
      });
    }

    test('"Lascia perdere": la lista che hai resta come prima', () async {
      pannello.risposte['get_live_categories'] = jsonEncode([
        {'category_id': '1', 'category_name': 'Sport'}
      ]);
      final c = ambiente();
      final r = c.read(catalogRefreshProvider);
      final f = r.refreshNow();
      r.interrompi();
      await f;
      expect(await c.read(allVodProvider.future), hasLength(2));
      expect(await c.read(allSeriesProvider.future), hasLength(1));
    });

    test('durante un video l automatico non tocca niente', () async {
      PlaybackActivity.active = true;
      await ambiente().read(catalogRefreshProvider).refreshNow(inSottofondo: true);
      expect(pannello.chiamate, isEmpty);
    });
  });

  test('e col pannello su, aggiornare chiede davvero tutto alla rete', () async {
    pannello.risposte.addAll({
      'get_live_categories': categorie,
      'get_live_streams': film,
      'get_vod_categories': categorie,
      'get_vod_streams': film,
    });
    final c = ambiente();
    expect(await c.read(catalogRefreshProvider).refreshNow(), isNull);
    expect(await c.read(catalogRefreshProvider).refreshNow(), isNull);
    expect(pannello.quante('get_vod_streams'), 2);
    expect(pannello.quante('get_live_streams'), 2);
  });

  test('il disco che non va non fa perdere la lista scaricata', () async {
    // Al posto della cartella della playlist c'è un file.
    StorageService.catalogs.createSync();
    File('${StorageService.catalogs.path}/p').writeAsStringSync('x');
    pannello.risposte['get_vod_streams'] = film;
    expect(await sessione().getVodStreams(), hasLength(2));
  });

  test('una voce storta non porta via l elenco', () async {
    final buona = {'stream_id': 1, 'name': 'Buona', 'category_id': '1'};
    pannello.risposte['get_vod_streams'] = jsonEncode([
      buona, {...buona, 'name': 1917}, {...buona, 'stream_icon': []}, {...buona, 'container_extension': 0},
    ]);
    pannello.risposte['get_live_streams'] = jsonEncode([
      buona, {...buona, 'epg_channel_id': 5}, {...buona, 'epg_channel_id': false}, {...buona, 'stream_icon': 0},
    ]);
    pannello.risposte['get_vod_categories'] = '[{"category_id":1,"category_name":2024}]';
    pannello.risposte['get_vod_info'] =
        '{"info":{"name":1917,"cast":["A","B"],"releasedate":2019},"movie_data":{"container_extension":"mkv"}}';
    expect((await sessione().getVodStreams()).map((v) => v.name), contains('1917'));
    expect(await sessione().getLiveStreams(), hasLength(4));
    expect((await sessione().getVodCategories()).single.name, '2024');
    final d = await sessione().getVodInfo('1');
    expect((d.name, d.cast, d.releaseDate, d.containerExtension), ('1917', 'A, B', '2019', 'mkv'));
  });

  test('gli episodi arrivano anche come liste (stagione 0 degli speciali)', () {
    Map<String, dynamic> ep(int n) => {'id': '$n', 'title': 'E$n', 'episode_num': n};
    SeriesDetail leggi(Object? e) =>
        SeriesDetail.fromJson('1', {'info': <String, dynamic>{}, 'episodes': e});
    expect(leggi({'1': [ep(1), ep(2)]}).episodesBySeason[1], hasLength(2));
    final conSpeciali = leggi([[ep(9)], [ep(1), ep(2)]]);
    expect(conSpeciali.episodesBySeason.keys, [0, 1]);
    expect(conSpeciali.episodesBySeason[1], hasLength(2));
    expect(leggi({'1': {'1': ep(1), '3': ep(3)}}).episodesBySeason[1], hasLength(2));
    expect(leggi([]).episodesBySeason, isEmpty);
    expect(leggi(null).episodesBySeason, isEmpty);
  });

  test('nei messaggi non c è mai la password', () async {
    for (final m in [
      'Connection closed while receiving data',
      'Connection closed before full header was received',
    ]) {
      pannello.risposte['get_vod_streams'] = (RequestOptions o) => HttpException(m, uri: o.uri);
      try {
        await sessione().getVodStreams();
        fail('doveva lanciare');
      } catch (e) {
        expect('$e', isNot(contains('segreta')));
        expect('$e', isNot(contains('panel.example.com')));
        expect('$e', contains(m), reason: 'il motivo grezzo resta');
      }
    }
  });

  test('caratteri speciali nella password', () {
    for (final pw in ['a#b', 'a?b', 'a/b', 'a%41b', 'a b', 'a|b']) {
      final u = Uri.parse(sessione(pw: pw).liveStreamUrl('77'));
      expect(u.pathSegments, ['live', 'mario123', pw, '77.ts']);
    }
    // Quello che in un indirizzo può stare così com'è resta com'era.
    expect(sessione(pw: 'a@b.it:1').liveStreamUrl('77'),
        'http://panel.example.com:8080/live/mario123/a@b.it:1/77.ts');
  });

  group('guida', () {
    final n = DateTime.now();
    List<int> xml(String canale) => utf8.encode(
        '<tv><programme start="${xmltvOra(n.subtract(const Duration(minutes: 90)))}" '
        'stop="${xmltvOra(n.subtract(const Duration(minutes: 30)))}" channel="$canale"><title>Prima</title></programme>'
        '<programme start="${xmltvOra(n.subtract(const Duration(minutes: 30)))}" '
        'stop="${xmltvOra(n.add(const Duration(minutes: 90)))}" channel="$canale"><title>Adesso</title></programme></tv>');
    String canali(int q, {required bool id}) => jsonEncode([
          for (var i = 0; i < q; i++)
            {'stream_id': i, 'name': 'C$i', 'category_id': '1', 'epg_channel_id': id && i > 0 ? 'c$i' : null}
        ]);

    test('chi non ha guida per il pannello non si chiede uno per uno', () async {
      pannello.risposte['get_live_streams'] = canali(30, id: true);
      final s = sessione(guida: EpgStore(fetch: () async => xml('c1')));
      expect(await s.getShortEpg('0'), isEmpty);
      expect(pannello.quante('get_short_epg'), 0);
      expect(await s.getShortEpg('1'), isNotEmpty);
    });

    test('un errore passeggero non lascia la mappa vuota', () async {
      pannello.risposte['get_live_streams'] = 403;
      pannello.risposte['get_short_epg'] = '{"epg_listings":[]}';
      final s = sessione(guida: EpgStore(fetch: () async => xml('c1')));
      expect(await s.getShortEpg('1'), isEmpty);
      pannello.risposte['get_live_streams'] = canali(3, id: true);
      expect(await s.getShortEpg('1'), isNotEmpty);
    });

    test('quella di ieri vale ancora se il pannello non la dà', () async {
      final f = File('${Directory.systemTemp.createTempSync('guida').path}/g.xml')
        ..writeAsBytesSync(xml('c1'))
        ..setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 13)));
      final store = EpgStore(fetch: () async => throw Exception('403'), cacheFile: f);
      expect(await store.ensureLoaded(), isTrue);
      expect(store.programsFor('c1')!.map((p) => p.title), contains('Adesso'));
    });
  });

  test('due partenze non cadono mai insieme', () async {
    final t = RequestThrottle(minGap: const Duration(milliseconds: 60));
    final inizi = <int>[];
    final sw = Stopwatch()..start();
    await Future.wait([
      for (var i = 0; i < 6; i++)
        t.run(() async {
          inizi.add(sw.elapsedMilliseconds);
          await Future<void>.delayed(const Duration(milliseconds: 20));
        })
    ]);
    for (var i = 1; i < inizi.length; i++) {
      expect(inizi[i] - inizi[i - 1], greaterThan(45), reason: '$inizi');
    }
  });

  testWidgets('la scheda di un film che non risponde si può riprovare', (t) async {
    var giri = 0;
    await t.pumpWidget(ProviderScope(
      overrides: [
        vodDetailProvider.overrideWith((ref, id) async {
          giri++;
          throw XtreamSessionException('Il server ha risposto con un errore (403).');
        }),
      ],
      child: MaterialApp(theme: AppTheme.dark, home: const VodDetailScreen(vodId: '2')),
    ));
    await t.pumpAndSettle();
    await t.tap(find.text('Riprova'));
    await t.pumpAndSettle();
    expect(giri, 2);
  });
}
