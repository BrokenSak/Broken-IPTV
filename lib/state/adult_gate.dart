import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/adult_filter.dart';
import '../data/services/adult_memory.dart';
import 'live_providers.dart';
import 'profile_providers.dart';
import 'series_providers.dart';
import 'vod_providers.dart';

/// Il cancello davanti alle liste che vivono sul dispositivo (Preferiti,
/// Continua a guardare): dice se un id si può mostrare *adesso*.
///
/// Quelle liste contengono solo un id e un nome, non la categoria: per sapere
/// se un titolo è porno bisogna cercarlo nel catalogo, che arriva dalla rete
/// qualche secondo dopo. Finché non risponde vale quello che sappiamo dai giri
/// precedenti ([AdultMemory]); se non sappiamo niente, si tiene nascosto.
class AdultGate {
  const AdultGate({
    required this.tipo,
    required this.adultIds,
    this.profilo = '',
    this.catalogoFallito = false,
  });

  /// `AdultMemory.live` / `.vod` / `.series`.
  final String tipo;

  /// La playlist in uso: quello che ricordiamo vale solo per lei.
  final String profilo;

  /// Gli id per adulti secondo il catalogo, oppure `null` se il catalogo non
  /// ha (ancora) risposto in questa sessione — errore di rete compreso.
  final Set<String>? adultIds;

  /// Il catalogo ha risposto male (rete giù, pannello fermo). Chi non è mai
  /// stato classificato resta nascosto lo stesso — ma è giusto dirlo, invece
  /// di lasciare una rotellina che gira per sempre.
  final bool catalogoFallito;

  /// Si può mostrare? Quando il catalogo ha parlato decide lui, e il verdetto
  /// viene messo da parte per il prossimo avvio.
  bool ammette(String? id) {
    if (id == null) return false;
    final nelCatalogo = adultIds?.contains(id);
    if (nelCatalogo != null) AdultMemory.annota(profilo, tipo, id, nelCatalogo);
    return mostraItemSalvato(
      ricordato: nelCatalogo == null ? AdultMemory.verdetto(profilo, tipo, id) : null,
      nelCatalogo: nelCatalogo,
    );
  }

  /// Nascosto solo perché non sappiamo ancora cosa sia — diverso da nascosto
  /// perché è porno. Serve a mostrare "un momento" invece di "non c'è niente".
  bool incerto(String? id) =>
      id != null && adultIds == null && AdultMemory.verdetto(profilo, tipo, id) == null;
}

AdultGate _cancello(Ref ref, String tipo, AsyncValue<Set<String>> catalogo) => AdultGate(
      tipo: tipo,
      adultIds: catalogo.value,
      profilo: ref.watch(selectedProfileIdProvider) ?? '',
      catalogoFallito: catalogo.hasError,
    );

final liveGateProvider = Provider<AdultGate>(
    (ref) => _cancello(ref, AdultMemory.live, ref.watch(adultLiveIdsProvider)));

final vodGateProvider = Provider<AdultGate>(
    (ref) => _cancello(ref, AdultMemory.vod, ref.watch(adultVodIdsProvider)));

final seriesGateProvider = Provider<AdultGate>(
    (ref) => _cancello(ref, AdultMemory.series, ref.watch(adultSeriesIdsProvider)));
