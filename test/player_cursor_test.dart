import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/core/fullscreen.dart';

/// Quando la freccia del mouse deve sparire dal video (richiesta utente: "su
/// windows a full screen deve sparire la freccia del mouse", e poi «se la
/// freccia la muovo devo vederla, sparisce solo se immobile per tot secondi»).
///
/// La regola è pura perché `PlayerScreen` non si può pompare sull'host (libmpv
/// nativo in initState): il widget si limita a passarla a un `MouseRegion`, e a
/// far ripartire il conto dell'immobilità a ogni movimento.
void main() {
  group('freccia del mouse sul video', () {
    test('sparisce su Windows a schermo intero, a controlli chiusi e mouse fermo',
        () {
      expect(
        hidePointerOverVideo(
          isDesktop: true,
          isFullscreen: true,
          uiVisible: false,
          immobile: true,
        ),
        isTrue,
      );
    });

    test('se il mouse si muove resta visibile', () {
      // Il difetto segnalato: a schermo intero, muovendo il mouse non si vedeva
      // dove si stava puntando.
      expect(
        hidePointerOverVideo(
          isDesktop: true,
          isFullscreen: true,
          uiVisible: false,
          immobile: false,
        ),
        isFalse,
      );
    });

    test('torna appena si apre qualcosa (controlli o overlay)', () {
      // Altrimenti ci sarebbero pulsanti da cliccare senza vedere il puntatore.
      for (final fermo in [true, false]) {
        expect(
          hidePointerOverVideo(
            isDesktop: true,
            isFullscreen: true,
            uiVisible: true,
            immobile: fermo,
          ),
          isFalse,
        );
      }
    });

    test('in finestra resta sempre visibile', () {
      // Fuori dal fullscreen la finestra ha bordi, barra e resto del desktop:
      // nascondere il puntatore lì renderebbe l'app inguidabile col mouse.
      for (final ui in [true, false]) {
        expect(
          hidePointerOverVideo(
            isDesktop: true,
            isFullscreen: false,
            uiVisible: ui,
            immobile: true,
          ),
          isFalse,
        );
      }
    });

    test('su Android non si nasconde nulla (non c\'è puntatore)', () {
      // Android è sempre fullscreen: senza il gate desktop la regola sarebbe
      // sempre vera anche dove non ha senso.
      expect(
        hidePointerOverVideo(
          isDesktop: false,
          isFullscreen: true,
          uiVisible: false,
          immobile: true,
        ),
        isFalse,
      );
    });

    test('l attesa è più corta di quella dei controlli', () {
      // Se no, andati via i controlli resterebbe la freccia da sola sopra il
      // film per un pezzo.
      expect(kPointerIdle, lessThan(const Duration(seconds: 5)));
    });
  });
  testWidgets('una freccia NASCOSTA riceve lo stesso il movimento', (tester) async {
    // ⚠️ Il perno di tutto: se `SystemMouseCursors.none` zittisse anche
    // `onHover`, la freccia sparita non tornerebbe **mai più** — sarebbe un
    // difetto peggiore di quello che si sta sistemando. Qui si fissa che il
    // cursore invisibile è solo un disegno: gli eventi arrivano comunque.
    var mosso = 0;
    await tester.pumpWidget(MaterialApp(
      home: MouseRegion(
        cursor: SystemMouseCursors.none,
        onHover: (_) => mosso++,
        child: const SizedBox.expand(),
      ),
    ));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(10, 10));
    addTearDown(mouse.removePointer);
    await tester.pump();
    await mouse.moveTo(const Offset(100, 100));
    await tester.pump();

    expect(mosso, greaterThan(0));
  });
}
