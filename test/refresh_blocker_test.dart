import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// `Override` non è ri-esportato da flutter_riverpod 3: vive qui.
import 'package:riverpod/misc.dart' show Override;

import 'package:broken_iptv/core/theme/app_theme.dart';
import 'package:broken_iptv/core/ui_mode.dart';
import 'package:broken_iptv/data/services/device_mode_service.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/presentation/common/refresh_blocker.dart';
import 'package:broken_iptv/presentation/screens/home/home_screen.dart';
import 'package:broken_iptv/state/catalog_refresh.dart';
import 'package:broken_iptv/state/update_providers.dart';

/// **Dalla schermata di aggiornamento si deve poter uscire.**
///
/// Segnalato dall'utente per conto di sua madre: «rimane bloccata sulla
/// schermata di update». Il riquadro copre tutto di proposito (una connessione
/// sola: navigare mentre scarica fa accodare ogni richiesta), ma non ha
/// Indietro né pulsanti — quindi ogni strada in cui non viene chiuso lascia una
/// TV inservibile, e di strade ce n'erano tre:
///
///  1. `refreshNow` che lancia: la riga che chiudeva il riquadro veniva
///     saltata (ora la chiusura sta in un `finally`);
///  2. un provider che fallisce e Riverpod 3 che lo **ritenta da solo** senza
///     mai completare il future (ora `retry: mai`, vedi `core/no_retry.dart`);
///  3. un pannello lentissimo: sei passi da 75 secondi di timeout (ora il
///     riquadro offre comunque un'uscita, e c'è un limite di tempo).
class _RefreshCheEsplode extends CatalogRefresh {
  _RefreshCheEsplode(super.ref);

  @override
  Future<String?> refreshNow({bool inSottofondo = false}) async {
    throw StateError('il mondo è finito');
  }
}

class _RefreshCheNonTornaMai extends CatalogRefresh {
  _RefreshCheNonTornaMai(super.ref);

  var interrotta = false;

  @override
  void interrompi() {
    interrotta = true;
    super.interrompi();
  }

  @override
  Future<String?> refreshNow({bool inSottofondo = false}) =>
      // Il pannello che fa il morto: nessun errore, semplicemente non torna.
      Future.any([]);
}

Widget _app(Widget home, {List<Override> overrides = const []}) => ProviderScope(
      overrides: [
        updateCheckProvider.overrideWith((ref) async => null),
        ...overrides,
      ],
      child: MaterialApp(theme: AppTheme.dark, home: home),
    );

void main() {
  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('broken_iptv_blocker');
    await StorageService.init(testPath: dir.path);
  });

  setUp(() => debugDeviceModeOverride = DeviceMode.tv);
  tearDown(() => debugDeviceModeOverride = null);

  testWidgets('all inizio non c è via d uscita: nemmeno Indietro', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(_app(Builder(builder: (c) {
      ctx = c;
      return const SizedBox.shrink();
    })));

    mostraAggiornamentoInCorso(ctx, RefreshBlocker());
    await tester.pump();
    expect(find.text('Sto aggiornando la lista'), findsOneWidget);

    // Il tasto Indietro del telecomando non deve chiuderlo: interromperebbe
    // uno scaricamento a metà per sbaglio.
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('Sto aggiornando la lista'), findsOneWidget);
    expect(find.text('Lascia perdere'), findsNothing);
  });

  testWidgets('dopo l attesa compare l uscita, e chiude davvero', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(_app(Builder(builder: (c) {
      ctx = c;
      return const SizedBox.shrink();
    })));

    final chiusura = RefreshBlocker();
    mostraAggiornamentoInCorso(ctx, chiusura);
    await tester.pump();

    await tester.pump(kAttesaPrimaDellUscita + const Duration(seconds: 1));
    expect(find.text('Lascia perdere'), findsOneWidget,
        reason: 'nessuna garanzia vale quanto poter premere qualcosa');

    await tester.tap(find.text('Lascia perdere'));
    await tester.pumpAndSettle();
    expect(find.text('Sto aggiornando la lista'), findsNothing);

    // E chi aspettava può chiudere lo stesso senza portarsi via la schermata
    // sotto: `chiudi()` non deve fare una seconda pop.
    chiusura.chiudi();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('se l aggiornamento esplode, il riquadro si chiude comunque',
      (tester) async {
    await tester.pumpWidget(_app(
      const HomeScreen(),
      overrides: [
        // ⚠️ `onDispose` va rimesso qui: sostituendo il provider si perde
        // quello del suo corpo, e il timer delle 24 ore resterebbe appeso
        // (il test fallisce con "A Timer is still pending").
        catalogRefreshProvider.overrideWith((ref) {
          final r = _RefreshCheEsplode(ref);
          ref.onDispose(r.dispose);
          return r;
        }),
      ],
    ));
    await tester.pump(const Duration(milliseconds: 60));

    await tester.tap(find.text('Aggiorna lista'));
    await tester.pump();
    expect(find.text('Sto aggiornando la lista'), findsOneWidget);

    // L'eccezione arriva subito dopo: il riquadro deve sparire lo stesso.
    // ⚠️ Pompate contate, mai `pumpAndSettle`: lo sfondo della home è animato
    // all'infinito e non si ferma mai.
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.text('Sto aggiornando la lista'), findsNothing,
        reason: 'la chiusura sta in un finally, non su una riga che si può saltare');
    expect(find.text('Non riuscito, riprova'), findsOneWidget);
  });

  testWidgets('col pannello che non risponde mai, l uscita salva la serata',
      (tester) async {
    late _RefreshCheNonTornaMai refresher;
    await tester.pumpWidget(_app(
      const HomeScreen(),
      overrides: [
        catalogRefreshProvider.overrideWith((ref) {
          refresher = _RefreshCheNonTornaMai(ref);
          ref.onDispose(refresher.dispose);
          return refresher;
        }),
      ],
    ));
    await tester.pump(const Duration(milliseconds: 60));

    await tester.tap(find.text('Aggiorna lista'));
    await tester.pump();
    expect(find.text('Sto aggiornando la lista'), findsOneWidget);

    await tester.pump(kAttesaPrimaDellUscita + const Duration(seconds: 1));
    await tester.tap(find.text('Lascia perdere'));
    await tester.pumpAndSettle();

    expect(find.text('Sto aggiornando la lista'), findsNothing,
        reason: 'si esce anche se l\'aggiornamento non tornerà mai');
    expect(refresher.interrotta, isTrue,
        reason: 'e i passi rimasti non devono partire');
  });
}
