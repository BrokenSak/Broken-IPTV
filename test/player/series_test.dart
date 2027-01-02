import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/core/ui_mode.dart';
import 'package:broken_iptv/data/models/series_item.dart';
import 'package:broken_iptv/data/models/watch_progress.dart';
import 'package:broken_iptv/data/repositories/series_repository.dart';
import 'package:broken_iptv/data/repositories/watch_progress_repository.dart';
import 'package:broken_iptv/data/services/adult_memory.dart';
import 'package:broken_iptv/data/services/device_mode_service.dart';
import 'package:broken_iptv/data/services/skip_times_service.dart';
import 'package:broken_iptv/data/services/xtream_session.dart';
import 'package:broken_iptv/presentation/screens/player/player_controls.dart';
import 'package:broken_iptv/presentation/screens/player/player_screen.dart';
import 'package:broken_iptv/state/series_providers.dart';
import 'package:broken_iptv/state/skip_times_providers.dart';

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

/// L'archivio delle sigle: sa solo della prima puntata.
class _Times extends SkipTimesService {
  final asked = <(String, int, int)>[];

  @override
  Future<String?> findSeries(String endpoint, String name, int? year) async => '7';

  @override
  Stream<SkipTimes> load({
    required String endpoint,
    required String tmdbId,
    required int season,
    required int episode,
    required Duration video,
  }) async* {
    asked.add((tmdbId, episode, video.inSeconds));
    if (episode != 1) return;
    // Un archivio sa la sigla, e un altro, più tardi, il resto.
    const first = SkipTimes(intro: (start: Duration(seconds: 60), end: Duration(seconds: 100)));
    yield first;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    yield first.orElse(const SkipTimes(
      recap: (start: Duration(seconds: 20), end: Duration(seconds: 57)),
      credits: Duration(seconds: 480),
    ));
  }
}

WatchProgress? _saved(String series, String episode) =>
    WatchProgressRepository().get(WatchProgress.seriesKey(series, episode));

Future<ProviderContainer> _open(WidgetTester t, String series,
    {required int resumeMs, SkipTimesService? times}) async {
  t.view
    ..physicalSize = const Size(1600, 900)
    ..devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final container = ProviderContainer(overrides: [
    seriesRepositoryProvider.overrideWith((ref) async => _Series()),
    if (times != null) skipTimesServiceProvider.overrideWithValue(times),
  ]);
  if (times != null) AdultMemory.annota('', AdultMemory.series, series, false);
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
      // A ottanta secondi dalla fine è all'87%, sotto la soglia del «visto»: il
      // pulsante sul video non c'è ancora, quello nella barra sì.
      for (final (resumeMs, floating) in [(520000, false), (557000, true)]) {
        final container = await _open(t, 'coda$resumeMs', resumeMs: resumeMs);
        expect(shows('Prossimo episodio'), floating);
        await t.tap(floating ? find.text('Prossimo episodio') : find.byIcon(Icons.skip_next));
        expect(
            await until(t, () => (engine('path') ?? '').endsWith('e2.mkv') && engineTime > 0, 8),
            isTrue);
        expect(_saved('coda$resumeMs', 'e1')!.finished, isTrue);
        await closePlayer(t, container);
      }
    });

    testWidgets('salta sigla: porta alla fine della sigla e sparisce', (t) async {
      writeMkv('${dir.path}/e1.mkv', declared: 600);
      final times = _Times();
      final container = await _open(t, 'sigla', resumeMs: 70000, times: times);
      // Appena ripresa si offre di ricominciare: la sigla aspetta il suo turno.
      expect(shows('Ricomincia da capo'), isTrue);
      expect(shows('Salta sigla'), isFalse);
      expect(await until(t, () => shows('Salta sigla'), 8), isTrue);
      expect(shows('Ricomincia da capo'), isFalse);
      await t.tap(find.text('Salta sigla'));
      expect(await until(t, () => engineTime >= 99.5, 5), isTrue);
      expect(engineTime, lessThan(105));
      await wait(t, 0.5);
      expect(shows('Salta sigla'), isFalse);
      expect(shows('Ricomincia da capo'), isFalse);
      expect(times.asked, [('7', 1, 600)], reason: 'una domanda per puntata');
      await closePlayer(t, container);
    });

    testWidgets('salta riassunto: dopo la scena in mezzo tocca alla sigla', (t) async {
      writeMkv('${dir.path}/e1.mkv', declared: 600);
      final container = await _open(t, 'riassunto', resumeMs: 0, times: _Times());
      final bar = t.widget<PlayerControlsPanel>(
          find.byType(PlayerControlsPanel, skipOffstage: false));
      bar.onSeek(const Duration(seconds: 25));
      expect(await until(t, () => shows('Salta riassunto'), 5), isTrue);
      expect(shows('Salta sigla'), isFalse);
      // Il pulsante non scappa da sotto il dito quando i comandi vanno e vengono,
      // e si lascia prendere anche appena fuori dal bordo.
      final button = t.getRect(find.byType(PlayerFloatingAction));
      for (var i = 0; i < 2; i++) {
        await t.tapAt(const Offset(800, 300));
        await wait(t, 0.3);
        expect(t.getRect(find.byType(PlayerFloatingAction)), button);
      }
      await t.tapAt(button.bottomLeft + const Offset(-9, 9));
      expect(await until(t, () => engineTime >= 56.5, 5), isTrue);
      expect(engineTime, lessThan(60));
      await wait(t, 0.3);
      expect(shows('Salta riassunto'), isFalse);
      expect(await until(t, () => shows('Salta sigla'), 8), isTrue);
      await closePlayer(t, container);
    });

    testWidgets('titoli di coda veri: «Prossimo episodio» lì, e i tempi non '
        'passano alla puntata dopo', (t) async {
      writeMkv('${dir.path}/e1.mkv', declared: 600);
      writeMkv('${dir.path}/e2.mkv', declared: 500);
      final times = _Times();
      // Due minuti prima della fine: senza i tempi veri non ci sarebbe.
      final container = await _open(t, 'veri', resumeMs: 481000, times: times);
      expect(await until(t, () => shows('Prossimo episodio'), 3), isTrue);
      await t.tap(find.text('Prossimo episodio'));
      expect(await until(t, () => (engine('path') ?? '').endsWith('e2.mkv') && engineTime > 0, 8),
          isTrue);
      expect(_saved('veri', 'e1')!.finished, isTrue);
      expect(await until(t, () => times.asked.length == 2, 3), isTrue);
      expect(times.asked.last, ('7', 2, 500));
      final bar = t.widget<PlayerControlsPanel>(
          find.byType(PlayerControlsPanel, skipOffstage: false));
      bar.onSeek(const Duration(seconds: 70));
      expect(await until(t, () => engineTime >= 69, 5), isTrue);
      await wait(t, 1);
      expect(shows('Salta sigla'), isFalse, reason: 'era quella della prima');
      await closePlayer(t, container);
    });

    testWidgets('TV: basta un OK, e quello dopo non fa danni', (t) async {
      debugDeviceModeOverride = DeviceMode.tv;
      addTearDown(() => debugDeviceModeOverride = null);
      writeMkv('${dir.path}/e1.mkv', declared: 600);
      final container = await _open(t, 'tv', resumeMs: 0, times: _Times());
      final bar = t.widget<PlayerControlsPanel>(
          find.byType(PlayerControlsPanel, skipOffstage: false));
      bar.onSeek(const Duration(seconds: 62));
      expect(await until(t, () => shows('Salta sigla'), 5), isTrue);
      // Coi comandi aperti il fuoco resta su di loro; chiusi, passa al pulsante.
      final player = t.state(find.byType(PlayerScreen)) as dynamic;
      expect(await until(t, () => !(player.controlsVisibleForTest as bool), 8), isTrue);
      await wait(t, 0.3);
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      expect(await until(t, () => engineTime >= 99.5, 5), isTrue);
      await wait(t, 0.5);
      expect(shows('Salta sigla'), isFalse);
      expect(player.controlsVisibleForTest, isFalse);
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await wait(t, 0.3);
      expect(player.controlsVisibleForTest, isTrue, reason: 'il telecomando risponde ancora');
      expect(engineTime, greaterThan(99));
      await closePlayer(t, container);
    });
  });
}
