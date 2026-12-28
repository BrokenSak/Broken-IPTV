import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:broken_iptv/core/theme/app_theme.dart';
import 'package:broken_iptv/data/models/series_item.dart';
import 'package:broken_iptv/data/models/watch_progress.dart';
import 'package:broken_iptv/data/repositories/watch_progress_repository.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/data/services/xtream_session.dart';
import 'package:broken_iptv/presentation/screens/series/series_detail_screen.dart';
import 'package:broken_iptv/state/live_providers.dart';
import 'package:broken_iptv/state/resume.dart';
import 'package:broken_iptv/state/series_providers.dart';
import 'package:broken_iptv/state/watch_progress_providers.dart';

Episode _ep(int season, int n) => Episode(
    id: '$season-$n', title: 'Puntata $n', episodeNum: n, season: season, containerExtension: 'mkv');

final _series = SeriesDetail(seriesId: 's', name: 'Serie', episodesBySeason: {
  0: [_ep(0, 1)],
  2: [_ep(2, 1), _ep(2, 2)],
  1: [_ep(1, 1), _ep(1, 2)],
});

WatchProgress _seen(String episodeId, {required double fraction, int at = 1}) => WatchProgress(
      kind: WatchKind.series,
      vodId: null,
      seriesId: 's',
      episodeId: episodeId,
      episodeLabel: episodeId,
      name: 'Serie',
      imageUrl: null,
      url: 'http://vecchio/series/u/p/$episodeId.avi',
      positionMs: (fraction * 1000000).round(),
      durationMs: 1000000,
      updatedAt: at,
    );

void main() {
  final repo = WatchProgressRepository();

  setUpAll(() async {
    await StorageService.init(testPath: Directory.systemTemp.createTempSync('serie').path);
  });
  setUp(() async {
    await StorageService.watchProgressBox.clear();
    await StorageService.tombstonesBox.clear();
  });

  test('l\'episodio dopo, anche a cavallo delle stagioni', () {
    expect(_series.after('1-1')?.id, '1-2');
    expect(_series.after('1-2')?.id, '2-1');
    expect(_series.after('2-2'), isNull);
    expect(_series.after('mai visto'), isNull);
    expect(_series.after(null), isNull);
  });

  test('in una lista M3U le copie di una puntata non sono la puntata dopo', () {
    Episode ep(String id, int n) => Episode(
        id: id, title: 'Puntata $n', episodeNum: n, season: 1, containerExtension: 'mkv');
    final s = SeriesDetail(seriesId: 's', name: 'Serie', episodesBySeason: {
      1: [ep('m3u_ep_a', 7), ep('m3u_ep_a.2', 7), ep('m3u_ep_b', 8), ep('m3u_ep_b.2', 8)],
    });
    expect(s.after('m3u_ep_a')?.id, 'm3u_ep_b');
    expect(s.after('m3u_ep_a.2')?.id, 'm3u_ep_b');
    expect(s.after('m3u_ep_b'), isNull);
    // Guardata con la 1.18, e ora in un'altra serie.
    expect(s.after('m3u_ep_a.3')?.id, 'm3u_ep_b');
  });

  Future<Uri> tapOn(WidgetTester tester, WatchProgress p, {bool panelDown = false}) async {
    Uri? opened;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(ProviderScope(
      overrides: [
        xtreamSessionProvider.overrideWith(
            (ref) async => XtreamSession(host: 'http://nuovo', username: 'u', password: 'p')),
        seriesDetailProvider.overrideWith((ref, id) async {
          if (panelDown) throw Exception('giù');
          return _series;
        }),
      ],
      child: MaterialApp.router(
        routerConfig: GoRouter(routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Consumer(
              builder: (context, ref, _) => TextButton(
                  onPressed: () => openResume(context, ref, p), child: const Text('apri')),
            ),
          ),
          GoRoute(
              path: '/player',
              builder: (_, s) {
                opened = s.uri;
                return const SizedBox();
              }),
        ]),
      ),
    ));
    await tester.tap(find.text('apri'));
    await tester.tap(find.text('apri'), warnIfMissed: false);
    await tester.pumpAndSettle();
    return opened!;
  }

  testWidgets('Continua a guardare: finita una puntata si apre la successiva', (tester) async {
    await tester.runAsync(() => repo.save(_seen('2-1', fraction: 0.4)));
    var q = (await tapOn(tester, _seen('1-2', fraction: 0.99))).queryParameters;
    expect(q['url'], 'http://nuovo/series/u/p/2-1.mkv');
    expect(q['episodeId'], '2-1');
    expect(q['epLabel'], '1. Puntata 1');
    expect(q['resume'], '400000', reason: 'era già a metà');

    q = (await tapOn(tester, _seen('1-1', fraction: 0.5))).queryParameters;
    expect(q['episodeId'], '1-1');
    expect(q['resume'], '500000');

    q = (await tapOn(tester, _seen('2-2', fraction: 1))).queryParameters;
    expect(q['episodeId'], '2-2', reason: 'era l\'ultima');

    q = (await tapOn(tester, _seen('1-2', fraction: 1), panelDown: true)).queryParameters;
    expect(q['url'], 'http://nuovo/series/u/p/1-2.avi');
  });

  testWidgets('la scheda si apre sulla stagione che stai guardando', (tester) async {
    Future<String> season() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(ProviderScope(
        overrides: [
          seriesDetailProvider.overrideWith((ref, id) async => _series),
          seriesRepositoryProvider.overrideWith((ref) async => null),
        ],
        child: MaterialApp(theme: AppTheme.dark, home: const SeriesDetailScreen(seriesId: 's')),
      ));
      await tester.pumpAndSettle();
      return tester
          .widgetList<Text>(find.textContaining('Stagione'))
          .map((t) => t.data!)
          .firstWhere((t) => RegExp(r'\d').hasMatch(t));
    }

    expect(await season(), contains('1'), reason: 'non gli speciali');
    await tester.runAsync(() async {
      await repo.save(_seen('1-1', fraction: 1, at: 5));
      await repo.save(_seen('2-1', fraction: 0.2, at: 9));
    });
    expect(await season(), contains('2'));
  });

  test('tolta da Continua a guardare, le puntate viste restano viste', () async {
    await repo.save(_seen('1-1', fraction: 1, at: 5));
    await repo.save(_seen('1-2', fraction: 0.3, at: 9));
    final c = ProviderContainer();
    addTearDown(c.dispose);
    await c.read(watchProgressProvider.notifier).removeSeries('s');
    expect(repo.continueSeries(), isEmpty);
    final left = repo.getAll().single;
    expect((left.episodeId, left.finished), ('1-1', true));
  });
}
