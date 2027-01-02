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

void main() {
  group('i tempi dell\'archivio', () {
    // Breaking Bad 1x2, com'è davvero.
    final real = _answer(2901000, intro: [(314499, 331126)], credits: [(2848809, null)]);

    test('valgono se il video è di quella versione', () {
      for (final video in [2901000, 2890000, 2912000]) {
        final times = readSkipTimes(real, _ms(video))!;
        expect(times.intro, (start: _ms(314499), end: _ms(331126)));
        expect(times.credits, _ms(2848809));
      }
    });

    test('un altro montaggio, o una durata che non si sa: niente', () {
      expect(readSkipTimes(real, _ms(2850000)), isNull);
      expect(readSkipTimes(real, _ms(2700000)), isNull);
      expect(readSkipTimes(real, Duration.zero), isNull);
      expect(readSkipTimes({...real}..remove('group_duration_ms'), _ms(2901000)), isNull);
    });

    test('la copia presa dalla TV è il 4% più corta: i tempi si riportano', () {
      final times = readSkipTimes(real, _ms(2901000 * 23.976 / 25))!;
      expect(times.intro!.start.inSeconds, (314.499 * 23.976 / 25).floor());
      expect(times.credits!.inSeconds, (2848.809 * 23.976 / 25).floor());
      final back = readSkipTimes(real, _ms(2901000 * 25 / 23.976))!;
      expect(back.intro!.start.inSeconds, (314.499 * 25 / 23.976).floor());
    });

    test('inizio e fine lasciati vuoti sono quelli del video', () {
      final times = readSkipTimes(
          _answer(3163000, intro: [(null, 114179)], credits: [(3082864, null)]), _ms(3163000))!;
      expect(times.intro, (start: Duration.zero, end: _ms(114179)));
      expect(times.credits, _ms(3082864));
    });

    test('il riassunto, anche da solo', () {
      // Prison Break 1x5.
      final times = readSkipTimes(
          _answer(2640000, recap: [(0, 66639)], intro: [(436269, 466793)]), _ms(2640000))!;
      expect(times.recap, (start: Duration.zero, end: _ms(66639)));
      expect(times.intro, (start: _ms(436269), end: _ms(466793)));
      final alone = readSkipTimes(_answer(2640000, recap: [(null, 66639)]), _ms(2640000))!;
      expect((alone.recap?.end, alone.intro, alone.credits), (_ms(66639), null, null));
    });

    test('riassunto da zero a zero: la puntata non ce l\'ha', () {
      final times = readSkipTimes(
          _answer(2640000, recap: [(0, 0)], intro: [(436269, 466793)]), _ms(2640000))!;
      expect(times.recap, isNull);
      expect(times.intro, isNotNull);
    });

    test('quelli senza senso si scartano, e i buoni accanto restano', () {
      // Stranger Things 1x2: una coda segnata sulla sigla, più quella giusta.
      final mixed = _answer(3300000, credits: [(275985, 324887), (3193450, null)]);
      expect(readSkipTimes(mixed, _ms(3300000))!.credits, _ms(3193450));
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
        expect(readSkipTimes(bad, _ms(3300000)), isNull, reason: '$bad');
      }
      expect(readSkipTimes('<html>', _ms(3300000)), isNull);
      expect(readSkipTimes(null, _ms(3300000)), isNull);
    });
  });

  test('la domanda all\'archivio va dritta, senza passare dal nostro server', () async {
    final net = _Net((_) => _answer(2901000, intro: [(314499, 331126)]));
    final times = await _service(net)
        .load(tmdbId: '1396', season: 1, episode: 2, video: _ms(2901000));
    expect(times!.intro, isNotNull);
    expect(net.asked.single.host, 'api.theintrodb.org');
    expect(net.asked.single.queryParameters, {
      'tmdb_id': '1396', 'season': '1', 'episode': '2', 'duration_ms': '2901000',
      'details': 'true', 'merge_unknown': 'false',
    });
    net.answer = (_) => null;
    expect(await _service(net).load(tmdbId: '1', season: 1, episode: 1, video: _ms(2901000)),
        isNull);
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
          : {'items': [{'id': 70523, 't': 'Dark', 'n': 9}]});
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
      container.listen(skipTimesProvider(key), (_, _) {});
      return (await container.read(skipTimesProvider(key).future), net.asked);
    }

    test('con l\'id del pannello non serve cercare il nome', () async {
      final (times, asked) = await ask(series(tmdbId: '70523'), category: 'Netflix');
      expect(times!.intro, isNotNull);
      expect(asked.map((u) => u.host), ['api.theintrodb.org']);
      expect(asked.single.queryParameters['tmdb_id'], '70523');
    });

    test('senza id si passa dal nome', () async {
      final (times, asked) = await ask(series(), remembered: false);
      expect(times, isNotNull);
      expect(asked.first.path, '/v1/series');
      expect(asked.last.queryParameters['tmdb_id'], '70523');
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
