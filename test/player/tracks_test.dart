import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' show AudioTrack;

import 'package:broken_iptv/presentation/screens/player/player_controls.dart';
import 'package:broken_iptv/presentation/screens/player/player_screen.dart';
import 'package:broken_iptv/state/player_settings_providers.dart';

import 'support/engine_bench.dart';
import 'support/mkv.dart';

PlayerControlsPanel _controls(WidgetTester t) =>
    t.widget(find.byType(PlayerControlsPanel));

void main() {
  engineTests('audio e sottotitoli', () {
    Future<void> play(WidgetTester t, File file, {ProviderContainer? container}) async {
      await openPlayer(
          t, PlayerScreen(streamUrl: panel.url(file.uri.pathSegments.last), vodId: '1'),
          container: container);
      expect(await until(t, () => engineTime > 0.5, 8), isTrue);
    }

    testWidgets('parte in italiano, anche se l\'inglese si chiama «Dolby Digital»',
        (t) async {
      final file = writeMkv('${dir.path}/dolby.mkv', declared: 20, tracks: const [
        MkvTrack.audio('eng', 'Dolby Digital 5.1'),
        MkvTrack.audio('ita', 'Stereo'),
      ]);
      await play(t, file);
      expect(engine('aid'), '2');
      await closePlayer(t);
    });

    testWidgets('la lingua scelta a mano regge a una caduta', (t) async {
      final file = writeMkv('${dir.path}/lingue.mkv', declared: 600, actual: 8, tracks: const [
        MkvTrack.audio('eng', 'English'),
        MkvTrack.audio('ita', 'Italiano'),
      ]);
      await play(t, file);
      expect(engine('aid'), '2');
      _controls(t).onSelectAudio(const AudioTrack('1', 'English', 'eng'));
      expect(await until(t, () => shows('Riconnessione'), 14), isTrue);
      final before = panel.requests.length;
      await until(t, () => panel.requests.length > before && engine('aid') != 'no', 8);
      await wait(t, 0.4);
      expect(engine('aid'), '1');
      await closePlayer(t);
    });

    testWidgets('sottotitoli: prima quelli di testo; quelli a immagini li disegna '
        'il motore; quelli che non sa leggere non si propongono', (t) async {
      for (final (name, tracks, sid, drawn) in const [
        ('misti', [MkvTrack.images('ita'), MkvTrack.text('ita')], '2', 'no'),
        ('immagini', [MkvTrack.images('ita')], '1', 'yes'),
        ('testo', [MkvTrack.text('ita')], '1', 'no'),
        ('bluray', [MkvTrack.bluRay('ita'), MkvTrack.text('ita')], '2', 'no'),
      ]) {
        final container = ProviderContainer();
        await container.read(playerSettingsProvider.notifier).setSubtitlesEnabled(true);
        final file = writeMkv('${dir.path}/$name.mkv',
            declared: 20, tracks: [const MkvTrack.audio('ita'), ...tracks]);
        await play(t, file, container: container);
        expect(await until(t, () => engine('sid') == sid, 4), isTrue,
            reason: '$name: ${engine('sid')}');
        await wait(t, 0.3);
        expect(engine('sub-visibility'), drawn, reason: name);
        expect(_controls(t).subtitleTracks.map((s) => s.id), contains(sid));
        expect(_controls(t).subtitleTracks, hasLength(name == 'misti' ? 2 : 1));
        await closePlayer(t, container);
      }
    });

    testWidgets('solo sottotitoli illeggibili: lo dice', (t) async {
      final file = writeMkv('${dir.path}/soli.mkv',
          declared: 20, tracks: const [MkvTrack.audio('ita'), MkvTrack.bluRay('ita')]);
      await play(t, file);
      _controls(t).onSubtitlesChanged(true);
      expect(await until(t, () => shows('un formato che non si può leggere'), 2), isTrue);
      await closePlayer(t);
    });
  });
}
