import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/presentation/screens/player/player_screen.dart';

import 'support/engine_bench.dart';
import 'support/mkv.dart';

void main() {
  engineTests('server che si blocca', () {
    testWidgets('diretta muta da venti secondi: si ricollega', (t) async {
      writeMkv('${dir.path}/ferma.ts', declared: 60);
      panel.hangAfter = 30000; // tre secondi e poco di video
      await openPlayer(
          t, PlayerScreen(streamUrl: panel.url('ferma.ts'), isLive: true));
      expect(await until(t, () => engineTime > 2, 8), isTrue);
      panel.hangAfter = null;
      expect(await until(t, () => panel.requests.length > 1, 35), isTrue);
      expect(await until(t, () => engineTime > 4, 10), isTrue);
      await closePlayer(t);
    });
  });
}
