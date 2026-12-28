import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:broken_iptv/core/theme/app_theme.dart';
import 'package:broken_iptv/data/models/watch_progress.dart';
import 'package:broken_iptv/data/models/xtream_profile.dart';
import 'package:broken_iptv/data/services/adult_memory.dart';
import 'package:broken_iptv/data/services/discover_service.dart';
import 'package:broken_iptv/data/services/playlist_scope.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/data/services/xtream_session.dart';
import 'package:broken_iptv/presentation/screens/home/home_screen.dart';
import 'package:broken_iptv/state/catalog_refresh.dart';
import 'package:broken_iptv/state/home_providers.dart';
import 'package:broken_iptv/state/live_providers.dart';
import 'package:broken_iptv/state/profile_providers.dart';
import 'package:broken_iptv/state/update_providers.dart';

/// Un pannello lento che conta quante richieste ha aperte insieme. Ogni
/// playlist ha i suoi titoli, con gli stessi numeri.
class _Panel implements HttpClientAdapter {
  int open = 0, most = 0;
  final counts = <String, int>{};

  void reset() {
    most = open;
    counts.clear();
  }

  @override
  Future<ResponseBody> fetch(
      RequestOptions o, Stream<Uint8List>? s, Future<void>? cancelFuture) async {
    final action = (o.queryParameters['action'] ?? 'account') as String;
    final name = o.uri.host;
    counts[action] = (counts[action] ?? 0) + 1;
    if (++open > most) most = open;
    final whole = action.endsWith('streams') || action == 'get_series';
    await Future<void>.delayed(Duration(seconds: whole ? 6 : 1));
    open--;
    final Object body = switch (action) {
      'account' => {
          'user_info': {'exp_date': '${DateTime(2030).millisecondsSinceEpoch ~/ 1000}'},
        },
      'get_live_categories' => [
          {'category_id': '1', 'category_name': 'Sport'},
        ],
      'get_vod_categories' || 'get_series_categories' => [
          {'category_id': '1', 'category_name': 'Azione'},
          {'category_id': '9', 'category_name': 'XXX ADULTI'},
        ],
      'get_live_streams' => [
          {'stream_id': 1, 'name': 'Canale', 'category_id': '1'},
        ],
      'get_vod_streams' => [
          for (var i = 1; i < 6; i++)
            {'stream_id': i, 'name': 'Film $i di $name', 'category_id': '1', 'added': '$i'},
          {'stream_id': 77, 'name': 'Porno', 'category_id': '9', 'added': '99'},
        ],
      'get_series' => [
          for (var i = 1; i < 6; i++)
            {'series_id': i, 'name': 'Serie $i di $name', 'category_id': '1', 'last_modified': '$i'},
        ],
      _ => <Object>[],
    };
    return ResponseBody.fromString(jsonEncode(body), 200);
  }

  @override
  void close({bool force = false}) {}
}

class _NoDiscover extends DiscoverService {
  @override
  Future<List<DiscoverSection>> load(String endpoint) async => const [];
}

void main() {
  setUpAll(() async {
    await StorageService.init(testPath: Directory.systemTemp.createTempSync('home').path);
    for (final id in ['a', 'b']) {
      await StorageService.profilesBox.put(
          id, XtreamProfile(id: id, name: id, host: 'http://$id', username: 'u').toMap());
    }
    // Su "b" un film per adulti è rimasto a metà; lo si sa dall'ultima volta.
    await StorageService.watchProgressBox.put(
      PlaylistScope.key(
          'vod:77',
          PlaylistScope.of(
              const XtreamProfile(id: 'b', name: 'b', host: 'http://b', username: 'u'))),
      const WatchProgress(
        kind: WatchKind.vod,
        vodId: '77',
        seriesId: null,
        episodeId: null,
        episodeLabel: null,
        name: 'Porno',
        imageUrl: null,
        url: 'http://b/movie/u/p/77.mkv',
        positionMs: 600000,
        durationMs: 3600000,
        updatedAt: 1000,
      ).toMap(),
    );
    AdultMemory.annota('b', AdultMemory.vod, '77', true);
  });

  testWidgets('poche connessioni insieme, e niente dell\'altra playlist', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final panel = _Panel();
    final c = ProviderContainer(overrides: [
      updateCheckProvider.overrideWith((ref) async => null),
      discoverServiceProvider.overrideWithValue(_NoDiscover()),
      xtreamSessionProvider.overrideWith((ref) async => XtreamSession(
            host: 'http://${ref.watch(selectedProfileIdProvider)}',
            username: 'u',
            password: 'p',
            dio: Dio()..httpClientAdapter = panel,
          )),
    ]);
    c.read(selectedProfileIdProvider.notifier).select('a');

    // Ogni tanto si guarda cosa c'è a schermo.
    Future<void> run(int seconds, [void Function()? look]) async {
      for (var i = 0; i < seconds * 5; i++) {
        // Il disco è quello vero: col tempo finto non risponderebbe mai.
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 200));
        look?.call();
      }
    }

    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp.router(
        theme: AppTheme.dark,
        routerConfig: GoRouter(routes: [
          GoRoute(path: '/', builder: (_, _) => const HomeScreen()),
        ]),
      ),
    ));
    await run(40);
    expect(find.textContaining('di a'), findsWidgets);
    expect(panel.most, 4, reason: 'le tre liste di categorie e l\'abbonamento');
    expect(panel.counts.values, everyElement(1), reason: '${panel.counts}');
    expect(panel.counts, isNot(contains('get_live_streams')), reason: 'in Home non serve');

    panel.reset();
    unawaited(c.read(catalogRefreshProvider).refreshNow());
    await run(60);
    expect(panel.most, 2, reason: 'una lista alla volta, più l\'abbonamento');
    expect(panel.counts, hasLength(7));
    expect(panel.counts.values, everyElement(1), reason: '${panel.counts}');

    panel.reset();
    c.read(selectedProfileIdProvider.notifier).select('b');
    await run(40, () {
      expect(find.textContaining('di a'), findsNothing);
      expect(find.text('Porno'), findsNothing);
    });
    expect(find.textContaining('di b'), findsWidgets);
    expect(AdultMemory.verdetto('b', AdultMemory.vod, '77'), isTrue);
    expect(panel.most, 3);
    expect(panel.counts.values, everyElement(1), reason: '${panel.counts}');

    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });
}
