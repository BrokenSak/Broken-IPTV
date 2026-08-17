import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../state/catalog_refresh.dart';
import 'tv_focusable.dart';

/// Dopo quanto compare la via d'uscita.
///
/// Un aggiornamento normale dura una ventina di secondi: prima di allora un
/// tasto "Interrompi" servirebbe solo a far interrompere le cose a metà. Dopo,
/// vuol dire che il pannello sta facendo il difficile — e restare inchiodati
/// non è più un modo di proteggere la connessione, è una trappola.
const kAttesaPrimaDellUscita = Duration(seconds: 25);

/// Il riquadro che copre la schermata mentre la lista si aggiorna.
///
/// ⚠️ Blocca **davvero**, ed è la richiesta dell'utente: "se mi lasci la
/// possibilità di continuare a fare cose l'app mi lagga". Con una sola
/// connessione verso il pannello è esattamente ciò che succede — mentre
/// scarichi i cataloghi, ogni altra cosa che l'app chiede si accoda dietro e
/// sembra che l'app si sia impuntata. Meglio fermare tutto per venti secondi e
/// **dirlo**, che lasciar credere che sia rotta.
///
/// Come blocca:
///  * è una route modale, quindi i tocchi e i clic non arrivano sotto;
///  * `PopScope` mangia il tasto Indietro **finché non compare l'uscita**;
///  * fino a quel momento non contiene nessun elemento focusabile, quindi col
///    D-pad non c'è niente da premere per sbaglio.
///
/// ⚠️ **Ma un'uscita ci deve essere** (83° giro, segnalato: «mia madre dice che
/// rimane bloccata sulla schermata di update»). Un riquadro senza vie d'uscita
/// è a posto solo finché il codice che lo chiude viene eseguito sempre: bastava
/// un'eccezione fuori dal `try` di `refreshNow`, o un pannello che risponde a
/// rilento sei volte di fila (75 secondi di timeout per chiamata), e la TV
/// restava lì. Ora: `refreshNow` non lancia e non lascia lo stato appeso
/// (vedi lì), chi apre il riquadro lo chiude in un `finally`, e dopo
/// [kAttesaPrimaDellUscita] compare comunque un tasto — perché nessuna di
/// queste garanzie vale quanto poter premere qualcosa.
Future<void> mostraAggiornamentoInCorso(
  BuildContext context,
  RefreshBlocker chiusura,
) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.black87,
    builder: (dialogContext) {
      chiusura._attaccaA(dialogContext);
      return _RiquadroAggiornamento(chiusura: chiusura);
    },
  );
}

/// La maniglia del riquadro: chiuderlo è idempotente e non richiede sapere se
/// è ancora aperto.
///
/// ⚠️ Serve proprio a questo: prima il riquadro veniva chiuso da una singola
/// riga in mezzo a `_doRefresh`, e ogni strada che la saltava (un'eccezione,
/// il widget smontato) lo lasciava aperto per sempre. E chiuderlo due volte
/// sarebbe stato peggio: la seconda `pop` si sarebbe portata via la schermata
/// sotto.
class RefreshBlocker {
  BuildContext? _context;
  bool _chiuso = false;

  void _attaccaA(BuildContext context) {
    _context = context;
    // ⚠️ Chiusura chiesta **prima** che il riquadro esistesse: succede tutte le
    // volte che l'aggiornamento fallisce subito, perché `showDialog` costruisce
    // il riquadro al frame dopo. Senza questo, il riquadro comparirebbe dopo la
    // sua stessa chiusura e resterebbe lì per sempre — che è esattamente il
    // difetto da cui nasce tutto questo.
    if (_chiuso) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _pop());
    }
  }

  /// Chiude il riquadro se è ancora aperto. Si può chiamare quante volte si
  /// vuole, da chiunque, anche prima che il riquadro sia comparso.
  void chiudi() {
    if (_chiuso) return;
    _chiuso = true;
    _pop();
  }

  void _pop() {
    final context = _context;
    // Se l'utente l'ha già chiuso da sé (tasto o Indietro), il contesto della
    // route è smontato: niente da fare, e soprattutto niente pop di troppo —
    // il secondo si porterebbe via la schermata sotto.
    if (context != null && context.mounted) Navigator.of(context).pop();
  }

  /// Marca il riquadro come già chiuso, senza toccare il Navigator: lo chiama
  /// il riquadro stesso quando è l'utente ad andarsene.
  void _chiusoDaSolo() => _chiuso = true;
}

class _RiquadroAggiornamento extends ConsumerStatefulWidget {
  const _RiquadroAggiornamento({required this.chiusura});

  final RefreshBlocker chiusura;

  @override
  ConsumerState<_RiquadroAggiornamento> createState() => _RiquadroAggiornamentoState();
}

class _RiquadroAggiornamentoState extends ConsumerState<_RiquadroAggiornamento> {
  Timer? _timer;
  bool _uscita = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(kAttesaPrimaDellUscita, () {
      if (mounted) setState(() => _uscita = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Ferma i passi che non sono ancora partiti e chiude.
  void _basta() {
    ref.read(catalogRefreshProvider).interrompi();
    widget.chiusura._chiusoDaSolo();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final stato = ref.watch(catalogRefreshingProvider);
    final quanti = stato.totale == 0 ? '' : '${stato.passo} di ${stato.totale}';

    return PopScope(
      // Indietro non fa niente finché non c'è l'uscita; da lì in poi vale come
      // il tasto, altrimenti col telecomando ci sarebbero due modi di uscire
      // che si comportano in modo diverso.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _uscita) _basta();
      },
      child: Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 460),
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 30),
          decoration: BoxDecoration(
            color: AppColors.surfaceElevated,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.glassBorder),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 34,
                height: 34,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
              const SizedBox(height: 22),
              Text(
                'Sto aggiornando la lista',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 10),
              Text(
                stato.cosa.isEmpty
                    ? 'Un momento...'
                    : 'Scarico ${stato.cosa}${quanti.isEmpty ? '' : '  ·  $quanti'}',
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.textSecondary),
              ),
              const SizedBox(height: 16),
              Text(
                _uscita
                    ? 'Ci sta mettendo più del solito. Puoi lasciar perdere: la '
                        'lista che hai resta come prima.'
                    : 'Finché non ho finito l\'app non risponde: sta parlando col '
                        'pannello, e una cosa per volta.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontStyle: FontStyle.italic,
                  height: 1.4,
                ),
              ),
              if (_uscita) ...[
                const SizedBox(height: 22),
                TvFocusable(
                  borderRadius: 12,
                  // Punto d'atterraggio: senza, col telecomando comparirebbe un
                  // tasto che non si può raggiungere (§7).
                  autofocus: true,
                  onTap: _basta,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text(
                      'Lascia perdere',
                      style: TextStyle(color: Colors.black, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
