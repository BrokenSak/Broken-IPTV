import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/data/services/seek_memory.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/presentation/screens/player/player_controls.dart';
import 'package:broken_iptv/presentation/screens/player/player_screen.dart';

import 'support/engine_bench.dart';
import 'support/mkv.dart';

PlayerControlsPanel _controls(WidgetTester t) => t.widget<PlayerControlsPanel>(
    find.byType(PlayerControlsPanel, skipOffstage: false));

/// Salta a [second] e aspetta che il video scorra da lì. La barra non deve mai
/// tornare indietro.
Future<bool> _jump(WidgetTester t, int second, {double within = 12}) async {
  _controls(t).onSeek(Duration(seconds: second));
  await t.pump();
  return until(t, () {
    expect(shownPosition(t).inSeconds, greaterThanOrEqualTo(second));
    return engineTime > second + 0.8 && engineTime < second + 30;
  }, within);
}

Future<void> _open(WidgetTester t, String id) async {
  // Venti secondi subito e il resto piano: i salti cadono fuori dalla memoria.
  writeMkv('${dir.path}/$id.mkv', declared: 600, index: true);
  if (panel.hangAfter == null) panel.slowAfter = 200 << 10;
  await openPlayer(t, PlayerScreen(streamUrl: panel.url('$id.mkv'), vodId: id, resumeMs: 0));
  expect(await until(t, () => engineTime > 1.5, 8), isTrue);
}

void main() {
  engineTests('spostarsi', () {
    setUp(() => StorageService.prefsBox.delete('seek_by_reopening'));

    testWidgets('pannello normale: ci si sposta senza riaprire', (t) async {
      await _open(t, 'normale');
      expect(await _jump(t, 300), isTrue);
      expect(SeekMemory.mustReopen(panel.url('')), isFalse);
      await closePlayer(t);
    });

    testWidgets('pannello con un collegamento solo: riparte dal punto nuovo, e la '
        'volta dopo non si fa nemmeno rifiutare', (t) async {
      panel.single = true;
      await _open(t, 'solo');
      expect(await _jump(t, 300), isTrue);
      expect(panel.turnedAway, greaterThan(0), reason: 'se no la prova non prova niente');
      expect(SeekMemory.mustReopen(panel.url('')), isTrue);
      expect(shows('Riconnessione'), isFalse);

      final before = panel.turnedAway;
      expect(await _jump(t, 450), isTrue);
      expect(panel.turnedAway, before);

      // Vicino ci arriva con quello che ha già, senza chiedere niente.
      final asked = panel.requests.length;
      expect(await _jump(t, 460), isTrue);
      expect(panel.requests.length, asked);
      await closePlayer(t);
    });

    testWidgets('chi si sposta da fermo resta fermo, e riparte da lì', (t) async {
      panel.single = true;
      await _open(t, 'fermo');
      _controls(t).onPlayPause();
      expect(await until(t, () => engine('pause') == 'yes', 2), isTrue);
      _controls(t).onSeek(const Duration(seconds: 300));
      expect(await until(t, () => (engineTime - 300).abs() < 1 && panel.turnedAway > 0, 8), isTrue);
      expect(await until(t, () => find.byType(CircularProgressIndicator).evaluate().isEmpty, 4),
          isTrue, reason: 'la rotella non deve restare');
      await wait(t, 1);
      expect(engine('pause'), 'yes');
      expect(shownPosition(t).inSeconds, 300);
      _controls(t).onPlayPause();
      expect(await until(t, () => engineTime > 300.8, 5), isTrue);
      await closePlayer(t);
    });

    testWidgets('il collegamento è muto: non lo aspetta per sempre', (t) async {
      panel
        ..single = true
        ..hangAfter = 200 << 10;
      await _open(t, 'muto');
      expect(await _jump(t, 300, within: 13), isTrue);
      expect(shows('Riconnessione'), isFalse);
      expect(SeekMemory.mustReopen(panel.url('')), isFalse, reason: 'non ha rifiutato');
      await closePlayer(t);
    });

    testWidgets('il pannello si riprende dopo un rifiuto lungo', (t) async {
      await _open(t, 'lungo');
      panel.refuse = 403;
      _controls(t).onSeek(const Duration(seconds: 300));
      expect(await until(t, () => shows('Riconnessione'), 8), isTrue);
      expect(shownPosition(t).inSeconds, 300);
      panel.refuse = null;
      expect(await until(t, () => engineTime > 300.8, 12), isTrue);
      expect(shows('Riconnessione'), isFalse);
      await closePlayer(t);
    });
  });
}
