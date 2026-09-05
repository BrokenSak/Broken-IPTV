import 'storage_service.dart';

/// Quali film / serie / canali *salvati su questo dispositivo* sono roba per
/// adulti, messo da parte appena il catalogo lo dice.
///
/// ⚠️ Perché esiste. L'elenco dei porno si ricava dal catalogo intero
/// (`adultVodIdsProvider` & co.), che arriva dalla rete qualche secondo dopo
/// che la schermata è già disegnata. Le liste locali — Preferiti, Continua a
/// guardare — sono invece pronte subito, e tenerle in attesa a ogni avvio
/// vorrebbe dire una schermata vuota al posto della più usata dell'app. Qui si
/// tiene il verdetto già dato, così al riavvio il filtro è giusto dal primo
/// fotogramma senza aspettare niente.
///
/// Chi non è qui dentro *e* non è ancora nel catalogo caricato resta nascosto:
/// vedi `mostraItemSalvato` in `core/adult_filter.dart`.
class AdultMemory {
  static const live = 'live';
  static const vod = 'vod';
  static const series = 'series';

  /// La chiave porta dentro anche la playlist: lo stesso numero identifica
  /// film diversi su pannelli diversi, e un "no, quello è normale" preso in
  /// prestito dall'altra playlist rimetterebbe in giro esattamente quello che
  /// stiamo cercando di tenere fuori.
  static String _chiave(String profilo, String tipo, String id) => '$profilo|$tipo:$id';

  static Map<String, bool>? _cache;

  /// Il box si legge una volta sola, poi si vive di memoria: il cancello
  /// interroga questa mappa per ogni riquadro a ogni fotogramma, e deve
  /// costare quanto una lettura da `Map`.
  static Map<String, bool> get _mappa => _cache ??= {
        for (final k in StorageService.adultBox.keys)
          k.toString(): StorageService.adultBox.get(k)!,
      };

  /// `true`/`false` se lo sappiamo, `null` se nessuno l'ha mai stabilito.
  static bool? verdetto(String profilo, String tipo, String id) =>
      _mappa[_chiave(profilo, tipo, id)];

  /// Mette da parte il verdetto per il prossimo avvio.
  ///
  /// La scrittura su disco non si aspetta: chi legge trova già la risposta in
  /// memoria, e se l'app muore prima che il disco arrivi il giro dopo si torna
  /// semplicemente a "non lo so" — cioè a nascosto, che è il lato giusto.
  static void annota(String profilo, String tipo, String id, bool adulto) {
    final k = _chiave(profilo, tipo, id);
    if (_mappa[k] == adulto) return;
    _mappa[k] = adulto;
    StorageService.adultBox.put(k, adulto);
  }

  /// Dimentica tutto (lo "svuota cache" delle impostazioni): senza preferiti e
  /// senza cronologia questi verdetti non descrivono più niente.
  static Future<void> azzera() {
    _cache = {};
    return StorageService.adultBox.clear();
  }
}
