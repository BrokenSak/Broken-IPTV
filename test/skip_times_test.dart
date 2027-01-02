import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/data/models/series_item.dart';
import 'package:broken_iptv/data/models/xtream_category.dart';
import 'package:broken_iptv/data/services/adult_memory.dart';
import 'package:broken_iptv/data/services/skip_times_service.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/state/series_providers.dart';
import 'package:broken_iptv/state/skip_times_providers.dart';

/// Risponde al posto della rete, e tiene il conto di cosa si è chiesto.
class _Net implements HttpClientAdapter {
  _Net(this.answer);

  Object? Function(Uri url) answer;
  final asked = <Uri>[];

  @override
  Future<ResponseBody> fetch(
      RequestOptions options, Stream<Uint8List>? body, Future<void>? cancel) async {
    asked.add(options.uri);
    final json = answer(options.uri);
    return ResponseBody.fromString(jsonEncode(json ?? {'code': 'no_submissions'}),
        json == null ? 404 : 200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        });
  }

  @override
  void close({bool force = false}) {}
}

SkipTimesService _service(_Net net) => SkipTimesService(dio: Dio()..httpClientAdapter = net);

Map<String, Object?> _answer(
  int duration, {
  List<(int?, int?)> recap = const [],
  List<(int?, int?)> intro = const [],
  List<(int?, int?)> credits = const [],
}) =>
    {
      'type': 'tv',
      'group_duration_ms': duration,
      for (final (kind, list) in [('recap', recap), ('intro', intro), ('credits', credits)])
        kind: [
          for (final (start, end) in list) {'start_ms': start, 'end_ms': end, 'confidence': 0.8},
        ],
    };

Duration _ms(num ms) => Duration(milliseconds: ms.round());

bool _empty(SkipTimes t) => t.recap == null && t.intro == null && t.credits == null;

/// Un pezzo come lo danno SkipDB ([match]) e IntroDB.
Map<String, Object?> _piece(int? start, int? end, {String? match}) =>
    {'start_ms': start, 'end_ms': end, 'match': ?match};

void main() {
  group('i tempi dell\'archivio', () {
    // Breaking Bad 1x2, com'è davvero.
    final real = _answer(2901000, intro: [(314499, 331126)], credits: [(2848809, null)]);

    test('valgono se il video è di quella versione', () {
      for (final video in [2901000, 2890000, 2912000]) {
        final times = readTheIntroDb(real, _ms(video));
        expect(times.intro, (start: _ms(314499), end: _ms(331126)));
        expect(times.credits, _ms(2848809));
      }
    });

    test('un altro montaggio, o una durata che non si sa: niente', () {
      expect(_empty(readTheIntroDb(real, _ms(2850000))), isTrue);
      expect(_empty(readTheIntroDb(real, _ms(2700000))), isTrue);
      expect(_empty(readTheIntroDb(real, Duration.zero)), isTrue);
      expect(_empty(readTheIntroDb({...real}..remove('group_duration_ms'), _ms(2901000))), isTrue);
    });

    test('la copia presa dalla TV è il 4% più corta: i tempi si riportano', () {
      final times = readTheIntroDb(real, _ms(2901000 * 23.976 / 25));
      expect(times.intro!.start.inSeconds, (314.499 * 23.976 / 25).floor());
      expect(times.credits!.inSeconds, (2848.809 * 23.976 / 25).floor());
      final back = readTheIntroDb(real, _ms(2901000 * 25 / 23.976));
      expect(back.intro!.start.inSeconds, (314.499 * 25 / 23.976).floor());
    });

    test('inizio e fine lasciati vuoti sono quelli del video', () {
      final times = readTheIntroDb(
          _answer(3163000, intro: [(null, 114179)], credits: [(3082864, null)]), _ms(3163000));
      expect(times.intro, (start: Duration.zero, end: _ms(114179)));
      expect(times.credits, _ms(3082864));
    });

    test('il riassunto, anche da solo', () {
      // Prison Break 1x5.
      final times = readTheIntroDb(
          _answer(2640000, recap: [(0, 66639)], intro: [(436269, 466793)]), _ms(2640000));
      expect(times.recap, (start: Duration.zero, end: _ms(66639)));
      expect(times.intro, (start: _ms(436269), end: _ms(466793)));
      final alone = readTheIntroDb(_answer(2640000, recap: [(null, 66639)]), _ms(2640000));
      expect((alone.recap?.end, alone.intro, alone.credits), (_ms(66639), null, null));
    });

    test('riassunto da zero a zero: la puntata non ce l\'ha', () {
      final times = readTheIntroDb(
          _answer(2640000, recap: [(0, 0)], intro: [(436269, 466793)]), _ms(2640000));
      expect(times.recap, isNull);
      expect(times.noRecap, isTrue);
      expect(times.intro, isNotNull);
    });

    test('quelli senza senso si scartano, e i buoni accanto restano', () {
      // Stranger Things 1x2: una coda segnata sulla sigla, più quella giusta.
      final mixed = _answer(3300000, credits: [(275985, 324887), (3193450, null)]);
      expect(readTheIntroDb(mixed, _ms(3300000)).credits, _ms(3193450));
      for (final bad in [
        _answer(3300000, credits: [(0, 0)]),
        _answer(3300000, credits: [(274040, 330080)]),
        _answer(3300000, credits: [(3299500, null)]),
        _answer(3300000, credits: [(3400000, null)]),
        _answer(3300000, intro: [(331000, 314000)]),
        _answer(3300000, intro: [(0, 2000)]),
        _answer(3300000, intro: [(0, 600000)]),
        _answer(3300000, intro: [(2900000, 2960000)]),
        // Fallout 2x1: quasi sei minuti di «riassunto».
        _answer(3300000, recap: [(6000, 357000)]),
        _answer(3300000, recap: [(2900000, 2960000)]),
        _answer(3300000, recap: [(0, 0)]),
        _answer(3300000),
        <String, Object?>{'group_duration_ms': 3300000, 'intro': 'boh', 'credits': [1, {'start_ms': 'x'}]},
      ]) {
        expect(_empty(readTheIntroDb(bad, _ms(3300000))), isTrue, reason: '$bad');
      }
      expect(_empty(readTheIntroDb('<html>', _ms(3300000))), isTrue);
      expect(_empty(readTheIntroDb(null, _ms(3300000))), isTrue);
    });
  });

  group('gli altri archivi', () {
    final video = _ms(2640000);

    test('SkipDB: vale se la durata l\'ha riconosciuta', () {
      Map<String, Object?> answer(String match) => {
            'segments': {
              'recap': _piece(0, 66000, match: match),
              'intro': _piece(436000, 467000, match: match),
              'outro': _piece(2600000, 2640000, match: match),
              'preview': null,
            },
          };
      for (final match in ['exact', 'shifted']) {
        final times = readSkipDb(answer(match), video, sameCut: false);
        expect(times.recap, (start: Duration.zero, end: _ms(66000)));
        expect(times.intro, (start: _ms(436000), end: _ms(467000)));
        expect(times.credits, _ms(2600000));
        expect(times.sameCut, match == 'exact');
      }
      expect(_empty(readSkipDb(answer('out-of-range'), video, sameCut: true)), isTrue);
      // Non sa quanto durava il suo: conta se lo dice qualcun altro.
      expect(_empty(readSkipDb(answer('agnostic'), video, sameCut: false)), isTrue);
      expect(readSkipDb(answer('agnostic'), video, sameCut: true).intro, isNotNull);
    });

    test('SkipDB: da zero a zero, e risposte strane', () {
      final none = readSkipDb({
        'segments': {'recap': _piece(0, 0, match: 'exact'), 'intro': null, 'outro': 'boh'},
      }, video, sameCut: true);
      expect((none.recap, none.noRecap, none.noIntro), (null, true, false));
      for (final bad in [null, '<html>', <String, Object?>{}, {'segments': []}]) {
        expect(_empty(readSkipDb(bad, video, sameCut: true)), isTrue);
      }
    });

    test('IntroDB: solo se si sa che il montaggio è quello', () {
      Map<String, Object?> answer(int end) => {
            'recap': _piece(0, 66000),
            'intro': _piece(436000, 467000),
            'outro': _piece(2590000, end),
            'no_recap': false,
          };
      // La sua coda finisce dove finisce il video.
      final ends = readIntroDb(answer(2638000), video, sameCut: false);
      expect((ends.recap?.end, ends.intro?.end, ends.credits, ends.sameCut),
          (_ms(66000), _ms(467000), _ms(2590000), true));
      // Altrove: vale solo se lo ha già riconosciuto un altro.
      expect(_empty(readIntroDb(answer(2610000), video, sameCut: false)), isTrue);
      expect(readIntroDb(answer(2610000), video, sameCut: true).recap, isNotNull);
      expect(_empty(readIntroDb({...answer(0), 'outro': null}, video, sameCut: false)), isTrue);
      // I controlli sono gli stessi per tutti.
      expect(readIntroDb({'intro': _piece(0, 600000)}, video, sameCut: true).intro, isNull);
      expect(readIntroDb({'no_recap': true, 'recap': null}, video, sameCut: true).noRecap, isTrue);
      expect(_empty(readIntroDb('<html>', video, sameCut: true)), isTrue);
    });

    test('uno riempie i buchi dell\'altro, e non lo contraddice', () {
      SkipSegment at(int s) => (start: Duration(seconds: s), end: Duration(seconds: s + 30));
      final first = SkipTimes(intro: at(60), noRecap: true);
      final second = SkipTimes(
          recap: at(0), intro: at(200), credits: const Duration(minutes: 40), sameCut: true);
      final both = first.orElse(second);
      expect(both.intro, at(60));
      expect(both.recap, isNull, reason: 'il primo sa che non c\'è');
      expect(both.credits, const Duration(minutes: 40));
      expect(both.sameCut, isTrue);
      expect(const SkipTimes().orElse(second).recap, at(0));
      expect(second.orElse(first).noRecap, isFalse);
    });
  });

  group('le domande', () {
    final video = _ms(2640000);
    Future<List<SkipTimes>> load(_Net net, {String endpoint = 'https://x/'}) => _service(net)
        .load(endpoint: endpoint, tmdbId: '1396', season: 1, episode: 5, video: video)
        .toList();

    /// La sigla la sa il primo, la coda SkipDB, il riassunto IntroDB.
    Object? all(Uri url) => switch (url.host) {
          'x' => {'v': 1, 'imdb': 'tt0455275'},
          'api.theintrodb.org' => _answer(2640000, intro: [(436269, 466793)]),
          'api.skipdb.tv' => {
              'segments': {
                'intro': _piece(400000, 430000, match: 'exact'),
                'outro': _piece(2600000, null, match: 'exact'),
              },
            },
          'api.introdb.app' => {'recap': _piece(0, 66000), 'outro': _piece(2500000, 2640000)},
          _ => null,
        };

    test('vanno dritte agli archivi: dal nostro server solo il numero IMDb', () async {
      final net = _Net(all);
      final times = await load(net);
      final asked = {for (final u in net.asked) u.host: u.queryParameters};
      expect(net.asked, hasLength(4));
      expect(net.asked.firstWhere((u) => u.host == 'x').path, '/v1/series');
      expect(asked, {
        'x': {'id': '1396'},
        'api.theintrodb.org': {
          'tmdb_id': '1396', 'season': '1', 'episode': '5', 'duration_ms': '2640000',
          'details': 'true', 'merge_unknown': 'false',
        },
        'api.skipdb.tv': {
          'imdb_id': 'tt0455275', 'season': '1', 'episode': '5', 'duration': '2640',
        },
        'api.introdb.app': {'imdb_id': 'tt0455275', 'season': '1', 'episode': '5'},
      });
      // Ognuno aggiunge il suo, senza toccare ciò che si sapeva.
      expect(times.map((t) => t.intro?.end), List.filled(3, _ms(466793)));
      expect(times.map((t) => t.credits), [null, _ms(2600000), _ms(2600000)]);
      expect(times.map((t) => t.recap?.end), [null, null, _ms(66000)]);
    });

    test('chi non risponde non ferma gli altri', () async {
      Future<SkipTimes> without(String host) async =>
          (await load(_Net((u) => u.host == host ? null : all(u)))).last;
      var times = await without('api.theintrodb.org');
      expect((times.intro?.end, times.credits, times.recap?.end),
          (_ms(430000), _ms(2600000), _ms(66000)));
      times = await without('api.skipdb.tv');
      expect((times.intro?.end, times.credits, times.recap?.end),
          (_ms(466793), _ms(2500000), _ms(66000)));
      times = await without('api.introdb.app');
      expect((times.intro?.end, times.credits, times.recap), (_ms(466793), _ms(2600000), null));
      expect(_empty((await load(_Net((_) => null))).last), isTrue);
    });

    test('senza numero IMDb si chiede solo al primo', () async {
      // Server vecchio, serie che TMDB non conosce, risposta strana, nessun server.
      for (final answer in [null, {'v': 1}, {'imdb': 'nm1'}, {'imdb': 7}]) {
        final net = _Net((u) => u.host == 'x' ? answer : all(u));
        expect((await load(net)).last.intro?.end, _ms(466793));
        expect(net.asked.map((u) => u.host), unorderedEquals(['x', 'api.theintrodb.org']));
      }
      final net = _Net(all);
      await load(net, endpoint: '');
      expect(net.asked.single.host, 'api.theintrodb.org');
    });
  });

  test('una serie si cerca per nome: con le etichette, poi senza', () async {
    final net = _Net((url) => {
          'v': 1,
          'items': [
            if (url.queryParameters['q'] == 'Dark')
              {'id': 70523, 't': 'Dark', 'y': 2017, 'n': 7000},
          ],
        });
    final service = _service(net);
    expect(await service.findSeries('https://x/', 'IT - Dark (2017) 4K', null), '70523');
    expect(net.asked.map((u) => u.queryParameters['q']), ['IT - Dark', 'Dark']);
    expect(net.asked.first.toString(), startsWith('https://x/v1/series?'));
    expect(await service.findSeries('https://x', 'Dark', 1999), isNull, reason: 'altro anno');

    net.asked.clear();
    net.answer = (_) => null;
    expect(await service.findSeries('https://x', 'IT - Dark', null), isNull);
    expect(net.asked, hasLength(1), reason: 'server vecchio o giù: non si insiste');
    expect(await service.findSeries('', 'Dark', null), isNull);
  });

  group('quando si chiede', () {
    setUpAll(() => StorageService.init(
        testPath: Directory.systemTemp.createTempSync('broken_iptv_skip').path));
    setUp(AdultMemory.azzera);

    SeriesDetail series({String? tmdbId, int season = 1}) => SeriesDetail(
          seriesId: 's', name: 'Dark', categoryId: 'c', tmdbId: tmdbId,
          episodesBySeason: {
            season: [
              Episode(id: 'e2', title: '2', episodeNum: 2, season: season, containerExtension: 'mkv'),
            ],
          },
        );

    Future<(SkipTimes?, List<Uri>)> ask(SeriesDetail detail,
        {String? category, bool? remembered, String episode = 'e2'}) async {
      if (remembered != null) AdultMemory.annota('', AdultMemory.series, 's', remembered);
      final net = _Net((url) => url.host == 'api.theintrodb.org'
          ? _answer(2901000, intro: [(314499, 331126)])
          : url.queryParameters.containsKey('q')
              ? {'items': [{'id': 70523, 't': 'Dark', 'n': 9}]}
              : null);
      final container = ProviderContainer(overrides: [
        seriesDetailProvider.overrideWith((ref, id) async => detail),
        skipTimesServiceProvider.overrideWithValue(_service(net)),
        if (category != null)
          seriesCategoriesProvider
              .overrideWith((ref) async => [XtreamCategory(id: 'c', name: category)]),
      ]);
      addTearDown(container.dispose);
      if (category != null) await container.read(seriesCategoriesProvider.future);
      final key = (seriesId: 's', episodeId: episode, video: _ms(2901000));
      SkipTimes? times;
      container.listen(skipTimesProvider(key), (_, now) => times = now.value);
      // Chi non deve chiedere niente non finisce mai: gli si dà il tempo di sbagliare.
      for (var i = 0; i < 20 && times == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      return (times, net.asked);
    }

    test('con l\'id del pannello non serve cercare il nome', () async {
      final (times, asked) = await ask(series(tmdbId: '70523'), category: 'Netflix');
      expect(times!.intro, isNotNull);
      expect(asked.where((u) => u.queryParameters.containsKey('q')), isEmpty);
      final first = asked.firstWhere((u) => u.host == 'api.theintrodb.org');
      expect(first.queryParameters['tmdb_id'], '70523');
    });

    test('senza id si passa dal nome', () async {
      final (times, asked) = await ask(series(), remembered: false);
      expect(times, isNotNull);
      expect(asked.first.path, '/v1/series');
      expect(asked.first.queryParameters['q'], 'Dark');
      final first = asked.firstWhere((u) => u.host == 'api.theintrodb.org');
      expect(first.queryParameters['tmdb_id'], '70523');
    });

    test('di una serie per adulti, o mai classificata, non esce niente', () async {
      for (final (category, remembered) in [
        ('XXX SERIE', null), ('XXX SERIE', false), ('Netflix', true), (null, true), (null, null),
      ]) {
        await AdultMemory.azzera();
        final (times, asked) = await ask(series(), category: category, remembered: remembered);
        expect(times, isNull);
        expect(asked, isEmpty, reason: '$category $remembered');
      }
    });

    test('speciali e puntate che non si trovano: niente', () async {
      expect((await ask(series(season: 0), category: 'Netflix')).$2, isEmpty);
      expect((await ask(series(), category: 'Netflix', episode: 'altra')).$2, isEmpty);
    });
  });
}
