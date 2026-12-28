import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/core/ui_mode.dart';
import 'package:broken_iptv/data/services/device_mode_service.dart';
import 'package:broken_iptv/presentation/screens/player/player_screen.dart';

import 'support/engine_bench.dart';
import 'support/mkv.dart';

PlayerScreen _channel(String path) =>
    PlayerScreen(streamUrl: panel.url(path), isLive: true, channelName: 'Canale Uno');

void main() {
  engineTests('diretta', () {
    tearDown(() => debugDeviceModeOverride = null);

    testWidgets('il server chiude il flusso: si ricollega da sola', (t) async {
      writeMkv('${dir.path}/chiude.ts', declared: 5);
      await openPlayer(t, _channel('chiude.ts'));
      expect(await until(t, () => engineTime > 1, 8), isTrue);
      expect(await until(t, () => shows('Riconnessione'), 8), isTrue);
      final before = panel.requests.length;
      expect(await until(t, () => panel.requests.length > before && engineTime > 1, 8), isTrue);
      // Ripartita: via l'avviso e la rotella.
      expect(shows('Riconnessione'), isFalse);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await closePlayer(t);
    });

    testWidgets('un pacchetto audio rovinato non è una caduta', (t) async {
      writeMkv('${dir.path}/rovinato.ts',
          declared: 40,
          tracks: const [MkvTrack.mp2('ita')],
          brokenPackets: {for (var s = 1; s < 40; s += 2) s * 1000 ~/ 24});
      await openPlayer(t, _channel('rovinato.ts'));
      expect(await until(t, () => engineTime > 9, 14), isTrue);
      expect(panel.requests.length, 1);
      expect(shows('Riconnessione'), isFalse);
      await closePlayer(t);
    });

    testWidgets('Home e ritorno: libera il posto sul pannello, poi riparte da sola',
        (t) async {
      debugDeviceModeOverride = DeviceMode.tv;
      writeMkv('${dir.path}/lunga.ts', declared: 60);
      await openPlayer(t, _channel('lunga.ts'));
      expect(await until(t, () => engineTime > 2, 8), isTrue);

      leaveApp(t);
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(engine('path'), isNull, reason: 'in secondo piano non resta collegata');
      expect(panel.requests.length, 1);

      returnToApp(t);
      expect(await until(t, () => engineTime > 1, 8), isTrue);
      expect(engine('pause'), 'no');
      expect(panel.requests.length, 2);
      // Il telecomando risponde ancora: OK su «Canali» apre l'elenco.
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'player.primary');
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(shows('Tutti i canali'), isTrue);
      await closePlayer(t);
    });

    testWidgets('caduta con l\'app in secondo piano: non riparte di nascosto',
        (t) async {
      panel.refuse = 503;
      writeMkv('${dir.path}/torna.ts', declared: 60);
      await openPlayer(t, _channel('torna.ts'));
      expect(await until(t, () => shows('Riconnessione'), 6), isTrue);

      leaveApp(t);
      panel.refuse = null;
      final before = panel.requests.length;
      await Future<void>.delayed(const Duration(seconds: 4));
      expect(panel.requests.length, before);

      returnToApp(t);
      expect(await until(t, () => engineTime > 1, 6), isTrue);
      await closePlayer(t);
    });

  });
}
