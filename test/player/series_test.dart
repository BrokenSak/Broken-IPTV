import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/data/models/series_item.dart';
import 'package:broken_iptv/data/models/watch_progress.dart';
import 'package:broken_iptv/data/repositories/series_repository.dart';
import 'package:broken_iptv/data/repositories/watch_progress_repository.dart';
import 'package:broken_iptv/data/services/xtream_session.dart';
import 'package:broken_iptv/presentation/screens/player/player_screen.dart';
import 'package:broken_iptv/state/series_providers.dart';

import 'support/engine_bench.dart';
import 'support/mkv.dart';

/// Una serie di tre puntate, nei file `e1.mkv`, `e2.mkv`, `e3.mkv`.
class _Series extends SeriesRepository {
  _Series() : super(XtreamSession(host: 'http://finto', username: 'u', password: 'p'));

  @override
  Future<SeriesDetail> getDetail(String seriesId) async =>
      SeriesDetail(seriesId: seriesId, name: 'Serie', episodesBySeason: {
        1: [
          for (var i = 1; i <= 3; i++)
            Episode(
              id: 'e$i',
              title: 'Puntata $i',
              episodeNum: i,
              season: 1,
              containerExtension: 'mkv',
            ),
        ],
      });

  @override
  String episodeUrl(String episodeId, String containerExtension) =>
      panel.url('$episodeId.$containerExtension');
}

WatchProgress? _saved(String series, String episode) =>
    WatchProgressRepository().get(WatchProgress.seriesKey(series, episode));

Future<ProviderContainer> _open(WidgetTester t, String series, {required int resumeMs}) async {
  t.view
    ..physicalSize = const Size(1600, 900)
    ..devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final container = ProviderContainer(overrides: [
    seriesRepositoryProvider.overrideWith((ref) async => _Series()),
  ]);
  await container.read(seriesDetailProvider(series).future);
  await openPlayer(
    t,
    PlayerScreen(
      key: UniqueKey(),
      streamUrl: panel.url('e1.mkv'),
      seriesId: series,
      episodeId: 'e1',
      episodeLabel: '1. Puntata 1',
      channelName: '1. Puntata 1',
      resumeMs: resumeMs,
    ),
    container: container,
  );
  expect(await until(t, () => engineTime > resumeMs / 1000 + 0.5, 8), isTrue);
  return container;
}

void main() {
  engineTests('serie', () {
    testWidgets('la puntata dopo parte dall\'inizio, anche se il server ci mette '
        'due tentativi', (t) async {
      for (final n in [1, 2, 3]) {
        writeMkv('${dir.path}/e$n.mkv', declared: 600);
      }
      // Il punto di quella prima arrivava su quella nuova secondo l'istante
      // della pressione: si prova in momenti diversi.
      for (var round = 0; round < 5; round++) {
        final container = await _open(t, 's$round', resumeMs: 300000);
        await wait(t, round * 0.13);
        panel.refuse = 503;
        await t.tap(find.byIcon(Icons.skip_next));
        await wait(t, 0.5);
        panel.refuse = null;
        expect(await until(t, () => engineTime > 0.3, 8), isTrue);
        expect(engineTime, lessThan(5), reason: 'giro $round');
        expect(engine('path'), endsWith('e2.mkv'));
        await closePlayer(t, container);
        // Quella di prima non era ai titoli di coda: resta a metà.
        expect(_saved('s$round', 'e1')!.finished, isFalse);
        expect(_saved('s$round', 'e1')!.positionMs, greaterThanOrEqualTo(300000));
      }
    });

    testWidgets('dai titoli di coda: quella lasciata risulta vista', (t) async {
      writeMkv('${dir.path}/e1.mkv', declared: 600);
      writeMkv('${dir.path}/e2.mkv', declared: 600);
      // Mancano ottanta secondi: è all'87%, sotto la soglia del «visto».
      final container = await _open(t, 'coda', resumeMs: 520000);
      expect(shows('Prossimo episodio'), isTrue);
      await t.tap(find.text('Prossimo episodio'));
      expect(await until(t, () => (engine('path') ?? '').endsWith('e2.mkv') && engineTime > 0, 8),
          isTrue);
      expect(_saved('coda', 'e1')!.finished, isTrue);
      await closePlayer(t, container);
    });
  });
}
