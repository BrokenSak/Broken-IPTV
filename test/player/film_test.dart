import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/data/models/watch_progress.dart';
import 'package:broken_iptv/data/repositories/watch_progress_repository.dart';
import 'package:broken_iptv/presentation/screens/player/player_screen.dart';

import 'support/engine_bench.dart';
import 'support/mkv.dart';

int? _saved(String vodId) => WatchProgressRepository().get('vod:$vodId')?.positionMs;

Future<void> _leftAt(String vodId, int seconds, int total) =>
    WatchProgressRepository().save(WatchProgress(
      kind: WatchKind.vod,
      vodId: vodId,
      seriesId: null,
      episodeId: null,
      episodeLabel: null,
      name: 'Film',
      imageUrl: null,
      url: '',
      positionMs: seconds * 1000,
      durationMs: total * 1000,
      updatedAt: 1,
    ));

void main() {
  engineTests('film', () {
    testWidgets('riprende dal punto giusto, senza passare dall\'inizio', (t) async {
      writeMkv('${dir.path}/film.mkv', declared: 600);
      await openPlayer(
          t, PlayerScreen(streamUrl: panel.url('film.mkv'), vodId: '1', resumeMs: 300000));
      var lowest = double.infinity;
      await until(t, () {
        final now = engineTime;
        if (now >= 0 && now < lowest) lowest = now;
        return now > 301;
      }, 8);
      expect(lowest, closeTo(300, 1));
      expect(shows('Ricomincia da capo'), isTrue);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await closePlayer(t);
    });

    testWidgets('si interrompe a metà: si ricollega, poi lo dice, e il punto resta',
        (t) async {
      writeMkv('${dir.path}/meta.mkv', declared: 600, actual: 65);
      await _leftAt('2', 61, 600);
      await openPlayer(
          t, PlayerScreen(streamUrl: panel.url('meta.mkv'), vodId: '2', resumeMs: 61000));
      expect(await until(t, () => shows('Riconnessione'), 10), isTrue);
      expect(await until(t, () => shows('si interrompe qui'), 10), isTrue,
          reason: shownText(t));
      expect(_saved('2'), inInclusiveRange(61000, 65500));

      // «Riprova» riparte da lì, non dall'inizio.
      await t.tap(find.text('Riprova'));
      expect(await until(t, () => engineTime > 0, 8), isTrue);
      expect(engineTime, greaterThan(60));
      await closePlayer(t);
      expect(_saved('2'), inInclusiveRange(61000, 65500));
    });

    testWidgets('al posto del film arriva un avviso di pochi secondi: il punto resta, e '
        'appena il server si libera si riparte da lì', (t) async {
      writeMkv('${dir.path}/avviso.mkv', declared: 600, actual: 65);
      await _leftAt('8', 61, 600);
      await openPlayer(
          t, PlayerScreen(streamUrl: panel.url('avviso.mkv'), vodId: '8', resumeMs: 61000));
      expect(await until(t, () => shows('Riconnessione'), 10), isTrue);
      writeMkv('${dir.path}/avviso.mkv', declared: 15);
      expect(await until(t, () => shows('tentativo 3'), 15), isTrue, reason: shownText(t));
      expect(_saved('8'), inInclusiveRange(61000, 65500));

      writeMkv('${dir.path}/avviso.mkv', declared: 600);
      expect(await until(t, () => engineTime > 67, 15), isTrue, reason: '$engineTime');
      expect(engineTime, lessThan(70));
      await closePlayer(t);
      expect(_saved('8'), inInclusiveRange(66000, 71000));
    });

    testWidgets('un avviso visto dall\'inizio non si ripete e non si salva', (t) async {
      writeMkv('${dir.path}/avviso.mkv', declared: 4);
      await _leftAt('9', 2400, 6000);
      await openPlayer(t, PlayerScreen(streamUrl: panel.url('avviso.mkv'), vodId: '9'));
      expect(await until(t, () => shows('non risponde'), 10), isTrue, reason: shownText(t));
      await closePlayer(t);
      expect(_saved('9'), 2400000);
    });

    testWidgets('un avviso su un titolo mai aperto non lo fa risultare visto', (t) async {
      writeMkv('${dir.path}/avviso.mkv', declared: 4);
      await openPlayer(t, PlayerScreen(streamUrl: panel.url('avviso.mkv'), vodId: '10'));
      expect(await until(t, () => engineTime > 2, 8), isTrue);
      expect(
          await until(
              t, () => find.byIcon(Icons.play_circle_filled).evaluate().isNotEmpty, 10),
          isTrue,
          reason: shownText(t));
      await closePlayer(t);
      expect(_saved('10'), isNull);
    });

    testWidgets('server che non permette di partire da metà: lo dice, non si '
        'ricollega all\'infinito e non perde il punto, nemmeno dopo una caduta', (t) async {
      panel.seekable = false;
      writeMkv('${dir.path}/intero.mkv', declared: 600, actual: 11);
      await _leftAt('3', 400, 600);
      await openPlayer(
          t, PlayerScreen(streamUrl: panel.url('intero.mkv'), vodId: '3', resumeMs: 400000));
      expect(await until(t, () => shows('non si può riprendere da metà'), 8), isTrue,
          reason: shownText(t));
      expect(await until(t, () => shows('Riconnessione'), 14), isTrue, reason: shownText(t));
      expect(_saved('3'), 400000);

      // Di nuovo dall'inizio, fin oltre il punto della caduta.
      writeMkv('${dir.path}/intero.mkv', declared: 600);
      expect(await until(t, () => engineTime > 0 && engineTime < 8, 8), isTrue);
      expect(await until(t, () => engineTime > 13, 15), isTrue, reason: '$engineTime');
      expect(panel.requests.length, lessThanOrEqualTo(4));
      await closePlayer(t);
      expect(_saved('3'), 400000);
    });

    testWidgets('dieci pressioni rapide di «avanti» si sommano', (t) async {
      writeMkv('${dir.path}/salti.mkv', declared: 600);
      await openPlayer(t, PlayerScreen(streamUrl: panel.url('salti.mkv'), vodId: '4'));
      await until(t, () => engineTime > 1, 8);
      final from = shownPosition(t);
      for (var i = 0; i < 10; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await t.pump(const Duration(milliseconds: 60));
      }
      // A schermo si vede subito, il motore ci arriva appena ci si ferma.
      expect((shownPosition(t) - from).inSeconds, inInclusiveRange(98, 102));
      await wait(t, 1.5);
      expect(engineTime, inInclusiveRange(from.inSeconds + 98, from.inSeconds + 104));
      expect((shownPosition(t).inSeconds - engineTime).abs(), lessThan(2));
      await closePlayer(t);
    });

    testWidgets('app chiusa (finestrella tolta): lascia subito il collegamento, e '
        'riaprendola non riparte da solo', (t) async {
      writeMkv('${dir.path}/chiusa.mkv', declared: 600);
      await openPlayer(t,
          PlayerScreen(streamUrl: panel.url('chiusa.mkv'), vodId: 'chiusa', resumeMs: 60000));
      expect(await until(t, () => engineTime > 61, 8), isTrue);
      final asked = panel.requests.length;
      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        'com.brokeniptv/pip',
        const StandardMethodCodec().encodeMethodCall(const MethodCall('onClosed')),
        (_) {},
      );
      expect(await until(t, () => engine('path') == null, 2), isTrue);
      expect(_saved('chiusa'), greaterThan(60000));
      leaveApp(t);
      returnToApp(t);
      await wait(t, 2);
      expect(engine('path'), isNull);
      expect(panel.requests.length, asked);
      await closePlayer(t);
    });

    testWidgets('finito: risulta visto, e Play lo fa ricominciare', (t) async {
      writeMkv('${dir.path}/corto.mkv', declared: 90);
      await openPlayer(
          t, PlayerScreen(streamUrl: panel.url('corto.mkv'), vodId: '5', resumeMs: 87000));
      expect(await until(t, () => (_saved('5') ?? 0) > 89000, 10), isTrue);
      expect(shows('Riconnessione'), isFalse);

      await t.tap(find.byIcon(Icons.play_circle_filled));
      expect(await until(t, () => engineTime > 0 && engineTime < 5, 6), isTrue,
          reason: 'riparte dall\'inizio, non dal punto con cui era stato aperto '
              '(è a $engineTime)');
      await closePlayer(t);
    });

    testWidgets('file scaricato incompleto: lo dice, senza ricollegarsi', (t) async {
      final file = writeMkv('${dir.path}/scaricato.mkv', declared: 600, actual: 4);
      await openPlayer(t, PlayerScreen(streamUrl: file.path, vodId: '6'));
      expect(await until(t, () => shows('è incompleto'), 10), isTrue, reason: shownText(t));
      expect(shows('Riconnessione'), isFalse);
      await closePlayer(t);
    });

    testWidgets('file scaricato che non c\'è più: lo dice subito', (t) async {
      await openPlayer(t, PlayerScreen(streamUrl: '${dir.path}/sparito.mkv', vodId: '7'));
      expect(await until(t, () => shows('non si apre'), 4), isTrue, reason: shownText(t));
      await closePlayer(t);
    });
  });
}
