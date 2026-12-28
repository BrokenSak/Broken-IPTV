import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/data/services/content_source.dart';
import 'package:broken_iptv/presentation/screens/player/player_screen.dart';
import 'package:broken_iptv/state/live_providers.dart';

import 'support/engine_bench.dart';
import 'support/mkv.dart';

/// Una playlist di cui conta solo l'indirizzo dei canali.
class _Source implements ContentSource {
  @override
  String liveStreamUrl(String streamId, {String ext = 'ts'}) =>
      panel.url('live/UTENTE/PASSWORD/$streamId.$ext');

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

void main() {
  engineTests('canale che non risponde', () {
    testWidgets('si arrende in fretta, senza mostrare la password, e Riprova '
        'chiede il formato giusto', (t) async {
      panel.refuse = 403;
      final container = ProviderContainer(overrides: [
        xtreamSessionProvider.overrideWith((ref) async => _Source()),
      ]);
      await container.read(xtreamSessionProvider.future);
      await openPlayer(
        t,
        PlayerScreen(
          streamUrl: panel.url('live/UTENTE/PASSWORD/9.ts'),
          streamId: '9',
          isLive: true,
          channelName: 'Canale Nove',
        ),
        container: container,
      );
      final clock = Stopwatch()..start();
      expect(await until(t, () => shows('Riprova'), 40), isTrue);
      expect(clock.elapsed, lessThan(const Duration(seconds: 25)));
      expect(shows('Questo canale non risponde'), isTrue);
      expect(shownText(t), isNot(anyOf(contains('PASSWORD'), contains('http'))));
      // Ha provato tutti e due i formati.
      expect(panel.requests, contains(endsWith('.ts')));
      expect(panel.requests, contains(endsWith('.m3u8')));

      // Il canale è tornato: prima chiedeva l'altro formato, e serviva
      // insistere.
      panel
        ..refuse = null
        ..requests.clear();
      writeMkv('${dir.path}/9.ts', declared: 30);
      await t.tap(find.text('Riprova'));
      expect(await until(t, () => engineTime > 0, 6), isTrue);
      expect(panel.requests, [endsWith('/9.ts')]);
      expect(shows('Questo canale non risponde'), isFalse);
      await closePlayer(t, container);
    });
  });
}
