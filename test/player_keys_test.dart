import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/presentation/screens/player/player_keys.dart';

/// Rules for keys inside the player. The volume case is a real regression:
/// the player used to swallow the first key press to reveal its controls,
/// which ate the volume key too — the volume only moved from the 2nd press.
void main() {
  _backKeyRules();
  _remoteMediaKeys();
  _windowsShortcuts();
  const volumeKeys = [
    LogicalKeyboardKey.audioVolumeUp,
    LogicalKeyboardKey.audioVolumeDown,
    LogicalKeyboardKey.audioVolumeMute,
  ];

  group('volume keys', () {
    test('are always passed to the OS, whatever the player state', () {
      for (final key in volumeKeys) {
        for (final visible in [true, false]) {
          expect(
            playerKeyAction(key: key, isKeyDown: true, controlsVisible: visible),
            PlayerKeyAction.ignore,
            reason: 'volume must never be consumed nor open the menu',
          );
        }
      }
    });
  });

  group('OK', () {
    test('opens the controls when they are hidden', () {
      expect(
        playerKeyAction(
          key: LogicalKeyboardKey.select,
          isKeyDown: true,
          controlsVisible: false,
        ),
        PlayerKeyAction.revealControls,
      );
    });

    test('goes to the focused button once the controls are up (never closes)', () {
      // Closing is Back's job / the inactivity timer's: with the controls open
      // OK must press whatever the remote has selected.
      for (final key in [
        LogicalKeyboardKey.select,
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.gameButtonA,
      ]) {
        expect(
          playerKeyAction(key: key, isKeyDown: true, controlsVisible: true),
          PlayerKeyAction.pokeAndPass,
        );
      }
    });
  });

  group('other keys', () {
    test('reveal hidden controls without acting', () {
      expect(
        playerKeyAction(
          key: LogicalKeyboardKey.arrowDown,
          isKeyDown: true,
          controlsVisible: false,
        ),
        PlayerKeyAction.revealControls,
      );
    });

    test('keep the controls awake and pass through when visible', () {
      expect(
        playerKeyAction(
          key: LogicalKeyboardKey.arrowDown,
          isKeyDown: true,
          controlsVisible: true,
        ),
        PlayerKeyAction.pokeAndPass,
      );
    });

    test('key-up events are never acted on (only key-down drives the UI)', () {
      expect(
        playerKeyAction(
          key: LogicalKeyboardKey.select,
          isKeyDown: false,
          controlsVisible: true,
        ),
        PlayerKeyAction.ignore,
      );
    });
  });

  group('desktop keyboard media controls (Windows)', () {
    test('space toggles play/pause, arrows seek — whatever the controls state', () {
      for (final visible in [true, false]) {
        expect(
          playerKeyAction(
            key: LogicalKeyboardKey.space,
            isKeyDown: true,
            controlsVisible: visible,
            isDesktop: true,
          ),
          PlayerKeyAction.playPause,
        );
        expect(
          playerKeyAction(
            key: LogicalKeyboardKey.arrowRight,
            isKeyDown: true,
            controlsVisible: visible,
            isDesktop: true,
          ),
          PlayerKeyAction.seekForward,
        );
        expect(
          playerKeyAction(
            key: LogicalKeyboardKey.arrowLeft,
            isKeyDown: true,
            controlsVisible: visible,
            isDesktop: true,
          ),
          PlayerKeyAction.seekBackward,
        );
      }
    });

    test('not on live (no pause/seek there)', () {
      expect(
        playerKeyAction(
          key: LogicalKeyboardKey.space,
          isKeyDown: true,
          controlsVisible: false,
          isDesktop: true,
          isLive: true,
        ),
        PlayerKeyAction.revealControls,
      );
      expect(
        playerKeyAction(
          key: LogicalKeyboardKey.arrowRight,
          isKeyDown: true,
          controlsVisible: true,
          isDesktop: true,
          isLive: true,
        ),
        PlayerKeyAction.pokeAndPass,
      );
    });

    test('NOT on TV: arrows stay D-pad navigation, space is not a media key', () {
      // isDesktop defaults to false (TV/phone): arrows must not seek.
      expect(
        playerKeyAction(
          key: LogicalKeyboardKey.arrowRight,
          isKeyDown: true,
          controlsVisible: true,
        ),
        PlayerKeyAction.pokeAndPass,
      );
      expect(
        playerKeyAction(
          key: LogicalKeyboardKey.arrowLeft,
          isKeyDown: true,
          controlsVisible: false,
        ),
        PlayerKeyAction.revealControls,
      );
    });

    test('↑/↓ alzano e abbassano il volume, a controlli aperti o chiusi', () {
      for (final visible in [true, false]) {
        expect(
          playerKeyAction(
            key: LogicalKeyboardKey.arrowUp,
            isKeyDown: true,
            controlsVisible: visible,
            isDesktop: true,
          ),
          PlayerKeyAction.volumeUp,
        );
        expect(
          playerKeyAction(
            key: LogicalKeyboardKey.arrowDown,
            isKeyDown: true,
            controlsVisible: visible,
            isDesktop: true,
          ),
          PlayerKeyAction.volumeDown,
        );
      }
    });

    test('il volume con ↑/↓ vale anche sul live (a differenza di pausa/seek)',
        () {
      expect(
        playerKeyAction(
          key: LogicalKeyboardKey.arrowUp,
          isKeyDown: true,
          controlsVisible: false,
          isDesktop: true,
          isLive: true,
        ),
        PlayerKeyAction.volumeUp,
      );
      expect(
        playerKeyAction(
          key: LogicalKeyboardKey.arrowDown,
          isKeyDown: true,
          controlsVisible: true,
          isDesktop: true,
          isLive: true,
        ),
        PlayerKeyAction.volumeDown,
      );
    });

    test('↑/↓ NON toccano il volume su TV: lì sono il D-pad', () {
      // isDesktop di default = false (TV/telefono): le frecce devono restare
      // navigazione, altrimenti il telecomando non può più salire/scendere tra
      // i controlli.
      expect(
        playerKeyAction(
          key: LogicalKeyboardKey.arrowUp,
          isKeyDown: true,
          controlsVisible: true,
        ),
        PlayerKeyAction.pokeAndPass,
      );
      expect(
        playerKeyAction(
          key: LogicalKeyboardKey.arrowDown,
          isKeyDown: true,
          controlsVisible: false,
        ),
        PlayerKeyAction.revealControls,
      );
    });

    test('il volume si muove solo sul key-down, non sul rilascio', () {
      for (final key in [
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowDown,
      ]) {
        expect(
          playerKeyAction(
            key: key,
            isKeyDown: false,
            controlsVisible: true,
            isDesktop: true,
          ),
          PlayerKeyAction.ignore,
        );
      }
    });

    test('only key-down acts (holding does not thrash play/pause)', () {
      expect(
        playerKeyAction(
          key: LogicalKeyboardKey.space,
          isKeyDown: false,
          controlsVisible: true,
          isDesktop: true,
        ),
        PlayerKeyAction.ignore,
      );
    });
  });
}

void _backKeyRules() {
  group('Back non è mai roba del player', () {
    // ⚠️ Regressione segnalata sul Firestick: "premendo back durante la
    // riproduzione apre e chiude il player, fa robe strane". Back cadeva nel
    // caso "qualsiasi tasto", quindi a controlli nascosti veniva CONSUMATO per
    // riaprirli invece di uscire; premuto ancora li richiudeva, e tenuto
    // premuto faceva apri/chiudi a raffica sui key-repeat. Back è di PopScope,
    // che sbuccia già un livello per volta: overlay → controlli → uscita.
    for (final key in [
      LogicalKeyboardKey.goBack,
      LogicalKeyboardKey.browserBack,
      LogicalKeyboardKey.escape,
    ]) {
      test('${key.debugName}: ignorato a controlli nascosti', () {
        expect(
          playerKeyAction(key: key, isKeyDown: true, controlsVisible: false),
          PlayerKeyAction.ignore,
        );
      });

      test('${key.debugName}: ignorato a controlli visibili', () {
        expect(
          playerKeyAction(key: key, isKeyDown: true, controlsVisible: true),
          PlayerKeyAction.ignore,
        );
      });

      test('${key.debugName}: su desktop e sul live non riapre i controlli', () {
        expect(
          playerKeyAction(
              key: key,
              isKeyDown: true,
              controlsVisible: false,
              isDesktop: true,
              isLive: true),
          // Su Windows Esc chiude ciò che è aperto sopra il video.
          key == LogicalKeyboardKey.escape
              ? PlayerKeyAction.escape
              : PlayerKeyAction.ignore,
        );
      });
    }
  });
}

/// I tasti dedicati dei telecomandi (Fire TV: Riproduci/Pausa e i due di
/// spostamento), che prima aprivano soltanto i controlli.
void _remoteMediaKeys() {
  group('tasti multimediali del telecomando', () {
    PlayerKeyAction on(LogicalKeyboardKey key,
            {bool isLive = false, bool visible = false, bool isRepeat = false}) =>
        playerKeyAction(
          key: key,
          isKeyDown: !isRepeat,
          isRepeat: isRepeat,
          controlsVisible: visible,
          isLive: isLive,
        );

    test('agiscono a controlli aperti e chiusi', () {
      for (final visible in [true, false]) {
        expect(on(LogicalKeyboardKey.mediaPlayPause, visible: visible),
            PlayerKeyAction.playPause);
        expect(on(LogicalKeyboardKey.mediaFastForward, visible: visible),
            PlayerKeyAction.seekForward);
        expect(on(LogicalKeyboardKey.mediaRewind, visible: visible),
            PlayerKeyAction.seekBackward);
      }
    });

    test('«Riproduci» non mette in pausa, «Pausa» non fa ripartire', () {
      expect(on(LogicalKeyboardKey.mediaPlay), PlayerKeyAction.play);
      expect(on(LogicalKeyboardKey.mediaPause), PlayerKeyAction.pause);
    });

    test('tenuti premuti continuano a spostare, ma non lampeggia la pausa', () {
      expect(on(LogicalKeyboardKey.mediaFastForward, isRepeat: true),
          PlayerKeyAction.seekForward);
      expect(on(LogicalKeyboardKey.mediaPlayPause, isRepeat: true),
          PlayerKeyAction.ignore);
    });

    test('sulla diretta non c\'è niente da spostare né da fermare', () {
      for (final key in [
        LogicalKeyboardKey.mediaPlayPause,
        LogicalKeyboardKey.mediaPlay,
        LogicalKeyboardKey.mediaPause,
        LogicalKeyboardKey.mediaFastForward,
        LogicalKeyboardKey.mediaRewind,
      ]) {
        expect(on(key, isLive: true), PlayerKeyAction.revealControls);
      }
    });
  });
}

void _windowsShortcuts() {
  group('scorciatoie di Windows', () {
    PlayerKeyAction on(LogicalKeyboardKey key,
            {bool isDesktop = true, bool isRepeat = false, bool isLive = true}) =>
        playerKeyAction(
          key: key,
          isKeyDown: !isRepeat,
          isRepeat: isRepeat,
          controlsVisible: false,
          isDesktop: isDesktop,
          isLive: isLive,
        );

    test('M muto, F e F11 schermo intero, anche sulla diretta', () {
      expect(on(LogicalKeyboardKey.keyM), PlayerKeyAction.mute);
      expect(on(LogicalKeyboardKey.keyF), PlayerKeyAction.fullscreen);
      expect(on(LogicalKeyboardKey.f11), PlayerKeyAction.fullscreen);
    });

    test('solo su Windows', () {
      for (final key in [
        LogicalKeyboardKey.keyM,
        LogicalKeyboardKey.keyF,
        LogicalKeyboardKey.f11,
      ]) {
        expect(on(key, isDesktop: false), PlayerKeyAction.revealControls);
      }
    });

    test('tenute premute: il volume continua a salire, il muto non lampeggia', () {
      expect(on(LogicalKeyboardKey.arrowUp, isRepeat: true), PlayerKeyAction.volumeUp);
      expect(on(LogicalKeyboardKey.arrowRight, isRepeat: true, isLive: false),
          PlayerKeyAction.seekForward);
      expect(on(LogicalKeyboardKey.keyM, isRepeat: true), PlayerKeyAction.ignore);
      expect(on(LogicalKeyboardKey.f11, isRepeat: true), PlayerKeyAction.ignore);
    });
  });
}
