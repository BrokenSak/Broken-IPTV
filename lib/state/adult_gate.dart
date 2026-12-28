import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/adult_filter.dart';
import '../core/no_retry.dart';
import '../data/models/xtream_category.dart';
import '../data/services/adult_memory.dart';
import 'catalog_refresh.dart';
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
    required this.catalogo,
    this.profilo = '',
    this.catalogoFallito = false,
  });

  /// `AdultMemory.live` / `.vod` / `.series`.
  final String tipo;

  /// La playlist in uso: quello che ricordiamo vale solo per lei.
  final String profilo;

  /// Per ogni id del catalogo, se è per adulti; `null` se il catalogo non ha
  /// (ancora) risposto in questa sessione — errore di rete compreso.
  ///
  /// Chi non c'è (tolto o rinumerato dal pannello) non è "normale": è uno di
  /// cui il catalogo non dice niente, e vale quello che ricordiamo.
  final Map<String, bool>? catalogo;

  /// Il catalogo ha risposto male (rete giù, pannello fermo). Chi non è mai
  /// stato classificato resta nascosto lo stesso — ma è giusto dirlo, invece
  /// di lasciare una rotellina che gira per sempre.
  final bool catalogoFallito;

  /// Si può mostrare? Quando il catalogo ha parlato decide lui, e il verdetto
  /// viene messo da parte per il prossimo avvio.
  bool ammette(String? id) {
    if (id == null) return false;
    final nelCatalogo = catalogo?[id];
    if (nelCatalogo != null) AdultMemory.annota(profilo, tipo, id, nelCatalogo);
    return mostraItemSalvato(
      ricordato: nelCatalogo == null ? AdultMemory.verdetto(profilo, tipo, id) : null,
      nelCatalogo: nelCatalogo,
    );
  }

  /// Nascosto solo perché non sappiamo ancora cosa sia — diverso da nascosto
  /// perché è porno. Serve a mostrare "un momento" invece di "non c'è niente".
  bool incerto(String? id) =>
      id != null && catalogo == null && AdultMemory.verdetto(profilo, tipo, id) == null;
}

/// Il catalogo è arrivato vuoto: su cosa è per adulti non dice niente.
class CatalogoMutoException implements Exception {
  const CatalogoMutoException();
  @override
  String toString() => 'La lista è arrivata vuota.';
}

FutureProvider<Map<String, bool>> _catalogo<T>(
  FutureProvider<List<XtreamCategory>> categories,
  FutureProvider<List<T>> items,
  (String id, String category) Function(T) keys,
) =>
    // Usa e getta: chi smette di guardarlo a metà strada (parte un
    // aggiornamento) non deve lasciargli avviare anche il secondo scaricamento.
    FutureProvider.autoDispose((ref) async {
      // ⚠️ La sessione dice quando rifarlo; i due elenchi si leggono soltanto.
      // Guardandoli, al cambio di playlist ripartirebbero insieme.
      ref.watch(xtreamSessionProvider);
      final cats = await ref.read(categories.future);
      final all = cats.isEmpty || !ref.mounted ? const [] : await ref.read(items.future);
      if (all.isEmpty) throw const CatalogoMutoException();
      final adult = adultCategoryIds(cats);
      return {
        for (final (id, category) in all.cast<T>().map(keys)) id: adult.contains(category),
      };
    }, retry: mai);

Provider<AdultGate> _cancello(String tipo, FutureProvider<Map<String, bool>> catalogo) =>
    Provider((ref) {
      final profilo = ref.watch(selectedProfileIdProvider) ?? '';
      // ⚠️ L'aggiornamento scarica le liste una alla volta: guardarle da qui le
      // farebbe ripartire tutte insieme.
      if (ref.watch(catalogRefreshingProvider.select((s) => s.inCorso))) {
        return AdultGate(tipo: tipo, catalogo: null, profilo: profilo);
      }
      final c = ref.watch(catalogo);
      return AdultGate(
        tipo: tipo,
        // Mentre si ricarica, o dopo un errore, il valore è quello di prima:
        // magari di un'altra playlist.
        catalogo: c.isLoading || c.hasError ? null : c.value,
        profilo: profilo,
        catalogoFallito: c.hasError,
      );
    });

final liveGateProvider = _cancello(AdultMemory.live,
    _catalogo(liveCategoriesProvider, allChannelsProvider, (c) => (c.streamId, c.categoryId)));

final vodGateProvider = _cancello(AdultMemory.vod,
    _catalogo(vodCategoriesProvider, allVodProvider, (v) => (v.streamId, v.categoryId)));

final seriesGateProvider = _cancello(AdultMemory.series,
    _catalogo(seriesCategoriesProvider, allSeriesProvider, (s) => (s.seriesId, s.categoryId)));
