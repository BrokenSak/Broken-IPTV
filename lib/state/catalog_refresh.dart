import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/playback_activity.dart';
import '../core/under_test.dart';
import '../data/services/catalog_cache.dart';
import '../data/services/storage_service.dart';
import 'live_providers.dart';
import 'profile_providers.dart';
import 'series_providers.dart';
import 'vod_providers.dart';

/// A che punto è l'aggiornamento, per poterlo **mostrare**.
///
/// L'utente ha chiesto che l'aggiornamento a mano blocchi tutto: "se mi lasci
/// la possibilità di continuare a fare cose l'app mi lagga". Con una sola
/// connessione verso il pannello è vero — mentre scarichi i cataloghi, ogni
/// altra cosa che l'app chiede si mette in coda dietro. Quindi si blocca, ma va
/// detto perché: da qui esce il testo del riquadro.
class CatalogRefreshState {
  const CatalogRefreshState({
    this.inCorso = false,
    this.passo = 0,
    this.totale = 0,
    this.cosa = '',
  });

  final bool inCorso;
  final int passo;
  final int totale;

  /// Cosa sta scaricando adesso, in italiano ("i film", "le serie"…).
  final String cosa;
}

final catalogRefreshingProvider =
    NotifierProvider<_RefreshingNotifier, CatalogRefreshState>(
  _RefreshingNotifier.new,
);

class _RefreshingNotifier extends Notifier<CatalogRefreshState> {
  @override
  CatalogRefreshState build() => const CatalogRefreshState();

  void avvia(int totale) =>
      state = CatalogRefreshState(inCorso: true, totale: totale, cosa: 'la lista');
  void passo(int n, String cosa) =>
      state = CatalogRefreshState(
          inCorso: true, passo: n, totale: state.totale, cosa: cosa);
  void fine() => state = const CatalogRefreshState();
}

/// Aggiornamento dei cataloghi, a mano o ogni 24 ore.
///
/// Dal 75° giro l'aggiornamento **scarica davvero tutto** (canali, film,
/// serie), non solo le categorie TV: prima le liste arrivavano solo quando
/// aprivi quella sezione, ed è il motivo per cui la prima apertura di Film o
/// Serie faceva aspettare. Le **copertine no**: sono una per titolo, cioè
/// migliaia di file e diversi GB su un catalogo vero — continuano ad arrivare
/// mentre scorri.
class CatalogRefresh {
  CatalogRefresh(this._ref) {
    // Fuori dal costruttore: aggiornare legge provider, e leggerli mentre
    // questo si sta ancora costruendo è un rientro.
    //
    // ⚠️ Mai sotto `flutter test`: una schermata che monta la home farebbe
    // partire un aggiornamento vero, e `pumpAndSettle` aspetterebbe per
    // sempre qualcosa che sotto il finto orologio non finisce mai. Il
    // comportamento è coperto chiamando `refreshNow()` a mano
    // (catalog_prefetch_test), che è anche più onesto.
    if (!underFlutterTest) Future.microtask(() => _ifDue(daCapo: false));
    // Si guarda la data ogni ora invece di contare 24 ore: una TV che dorme
    // ferma i timer, e chi alla scadenza sta guardando un film aspetterebbe un
    // altro giorno intero.
    _timer = Timer.periodic(const Duration(hours: 1), (_) => _ifDue(daCapo: true));
  }

  final Ref _ref;
  late final Timer _timer;

  /// Qualcuno ha detto basta: l'utente col tasto del riquadro, o il guardiano
  /// qui sotto. I passi rimasti non partono.
  bool _interrotto = false;
  bool get interrotto => _interrotto;

  /// Quanto può durare al massimo un aggiornamento a mano prima che si fermi
  /// da solo.
  ///
  /// ⚠️ Non è teoria: il timeout di ricezione verso i pannelli è **75
  /// secondi** (`panel_http.dart`, tarato su pannelli dietro Cloudflare) e i
  /// passi sono sei — cioè fino a sette minuti e mezzo di schermata bloccata
  /// se il pannello fa il morto a ogni chiamata. Segnalato: «rimane bloccata
  /// sulla schermata di update».
  static const kLimite = Duration(minutes: 3);

  /// ⚠️ Il precarico vive più a lungo di chi l'ha lanciato: prosegue in
  /// sottofondo, e se intanto il provider viene buttato via (cambio playlist,
  /// ProviderScope ricostruito) leggere `_ref` esplode con UnmountedRef. Va
  /// controllato prima di ogni lettura, non solo all'inizio.
  bool _buttatoVia = false;
  static const _lastKey = 'catalog_last_refresh';
  static const _interval = Duration(hours: 24);

  /// Ferma i passi che devono ancora partire. Quello in volo finisce (Dio non
  /// si annulla da qui), ma dopo di lui non parte più niente.
  void interrompi() => _interrotto = true;

  void _ifDue({required bool daCapo}) {
    if (_buttatoVia) return;
    final last = StorageService.prefsBox.get(_lastKey) as int? ?? 0;
    // `abs`: segnata con l'orologio avanti, la data non deve bloccarlo per anni.
    final age = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(last)).abs();
    if (age >= _interval) _aggiorna(inSottofondo: true, daCapo: daCapo);
  }

  CatalogCache? get _cache {
    final id = _ref.read(selectedProfileIdProvider);
    return id == null ? null : CatalogCache.of(id);
  }

  /// Rifa i cataloghi dal pannello. Torna null se è andata, oppure il motivo.
  ///
  /// [inSottofondo] distingue le due chiamate: quella automatica delle 24 ore
  /// scende zitta e si ferma se è aperto un video; quella a mano invece
  /// **blocca la schermata** finché non ha finito, e per farlo aspetta tutto.
  ///
  /// ⚠️ **Non lancia mai, e non lascia mai lo stato "in corso"** (81°→83°
  /// giro). Prima l'unica cosa protetta era la chiamata alle categorie: tutto
  /// il resto — invalidare i provider, scrivere la data su Hive, perfino
  /// leggere il notifier — poteva esplodere, e allora `fine()` non veniva mai
  /// chiamato *e* chi aveva aperto il riquadro bloccante non arrivava mai a
  /// chiuderlo. Risultato: schermata di aggiornamento per sempre, senza
  /// Indietro e senza pulsanti (segnalato dall'utente per conto di sua madre).
  Future<String?> refreshNow({bool inSottofondo = false}) =>
      _aggiorna(inSottofondo: inSottofondo, daCapo: true);

  /// Senza [daCapo] si riempie solo quello che manca. È il caso dell'avvio: le
  /// copie hanno più di un giorno e la Home sta già richiedendo tutto; rifare la
  /// sessione da capo vorrebbe dire chiedere ogni lista due volte.
  Future<String?> _aggiorna({required bool inSottofondo, required bool daCapo}) async {
    // ⚠️ Prima di toccare qualunque cosa: con un video aperto nemmeno la
    // sessione va rifatta, è quella che gli dà gli indirizzi.
    if (inSottofondo && PlaybackActivity.active) return null;
    _interrotto = false;
    // Il guardiano: se il pannello risponde a rilento a ogni passo, si smette
    // da soli invece di tenere la TV ferma per sette minuti.
    final guardiano = inSottofondo
        ? null
        : Timer(kLimite, () => _interrotto = true);
    // Nullable solo per il `finally`: se leggere il notifier fallisse, lì non
    // ci sarebbe niente da chiudere.
    _RefreshingNotifier? daChiudere;
    // Solo quando il download in sottofondo è partito davvero: da lì in poi a
    // chiudere lo stato ci pensa il suo `whenComplete`, non il `finally`.
    var sottofondoAvviato = false;
    try {
      final avanzamento = _ref.read(catalogRefreshingProvider.notifier);
      daChiudere = avanzamento;
      avanzamento.avvia(6);
      if (daCapo) {
        // A manual/24h refresh must hit the panel for real, not be answered by
        // the disk cache.
        await _cache?.expire();
        _ref.invalidate(xtreamSessionProvider);
        _ref.invalidate(liveRepositoryProvider);
        _ref.invalidate(vodRepositoryProvider);
        _ref.invalidate(seriesRepositoryProvider);
        _ref.invalidate(liveCategoriesProvider);
        _ref.invalidate(vodCategoriesProvider);
        _ref.invalidate(seriesCategoriesProvider);
      }

      String? error;
      try {
        // La prima chiamata è anche la prova del nove: se il pannello non
        // risponde (irraggiungibile, credenziali sbagliate, troppe connessioni)
        // si scopre qui, non alla fine.
        avanzamento.passo(1, 'le categorie TV');
        await _ref.read(liveCategoriesProvider.future);
        if (await _restaLaVecchia()) {
          error = 'Il pannello non risponde: resta la lista di prima.';
        }
      } on NoActivePlaylistException {
        // No playlist selected yet — nothing to refresh, not a failure to report.
      } catch (e) {
        error = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      }

      if (error == null) {
        StorageService.prefsBox.put(_lastKey, DateTime.now().millisecondsSinceEpoch);
        if (inSottofondo) {
          // L'automatica non fa aspettare nessuno.
          final notifier = avanzamento;
          sottofondoAvviato = true;
          unawaited(_scaricaTutteLeListe().whenComplete(notifier.fine));
          return null;
        }
        await _scaricaTutteLeListe(avanzamento: avanzamento);
        if (await _restaLaVecchia()) {
          error = 'Alcuni elenchi non sono arrivati: restano quelli di prima.';
        }
      }
      return error;
    } catch (e) {
      // Qualunque cosa sia successa, chi aspetta deve poter chiudere.
      return 'Aggiornamento non riuscito.';
    } finally {
      guardiano?.cancel();
      // Se il download in sottofondo è partito, lo stato lo chiude il suo
      // `whenComplete`. In ogni altro caso — compreso un errore prima ancora
      // di partire — si chiude qui: uno stato "in corso" appeso lascerebbe il
      // tasto della home a girare per sempre, disabilitato.
      if (!sottofondoAvviato) {
        try {
          daChiudere?.fine();
        } catch (_) {}
      }
    }
  }

  Future<bool> _restaLaVecchia() async =>
      (await _ref.read(xtreamSessionProvider.future))?.servedOldCopy ?? false;

  /// Scarica canali, film e serie, uno dopo l'altro.
  ///
  /// ⚠️ **In sequenza, mai in parallelo**: l'abbonamento consente una sola
  /// connessione e il pannello risponde 458 quando gliene apri troppe (§6) —
  /// tre download insieme sono il modo più rapido per farsi bloccare.
  ///
  /// ⚠️ E si ferma se parte un video: con una connessione sola, scaricare
  /// mentre si guarda vuol dire schermo nero. Stessa regola del sync
  /// (`PlaybackActivity`), stesso motivo.
  Future<void> _scaricaTutteLeListe({_RefreshingNotifier? avanzamento}) async {
    var n = 1;
    Future<void> passo(String cosa, Future<void> Function() scarica) async {
      n++;
      // `_interrotto`: qualcuno ha chiuso il riquadro, o è scaduto il limite.
      // Il passo in volo lo finiamo, i prossimi non partono.
      if (PlaybackActivity.active || _buttatoVia || _interrotto) return;
      avanzamento?.passo(n, cosa);
      try {
        await scarica();
      } catch (_) {
        // Un catalogo che non risponde non deve rompere gli altri né far
        // comparire un errore: qui si sta solo scaldando la cache.
      }
    }

    await passo('i canali', () => _ref.read(allChannelsProvider.future));
    await passo('le categorie dei film', () => _ref.read(vodCategoriesProvider.future));
    await passo('i film', () => _ref.read(allVodProvider.future));
    await passo('le categorie delle serie', () => _ref.read(seriesCategoriesProvider.future));
    await passo('le serie', () => _ref.read(allSeriesProvider.future));
    if (!_buttatoVia) await _cache?.prune();
  }

  void dispose() {
    _buttatoVia = true;
    _timer.cancel();
  }
}

final catalogRefreshProvider = Provider<CatalogRefresh>((ref) {
  final refresher = CatalogRefresh(ref);
  ref.onDispose(refresher.dispose);
  return refresher;
});
