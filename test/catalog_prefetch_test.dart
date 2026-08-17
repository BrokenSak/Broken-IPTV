import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/core/playback_activity.dart';
import 'package:broken_iptv/data/models/channel.dart';
import 'package:broken_iptv/data/models/series_item.dart';
import 'package:broken_iptv/data/models/vod_item.dart';
import 'package:broken_iptv/data/models/xtream_category.dart';
import 'package:broken_iptv/data/repositories/live_repository.dart';
import 'package:broken_iptv/data/repositories/series_repository.dart';
import 'package:broken_iptv/data/repositories/vod_repository.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/state/catalog_refresh.dart';
import 'package:broken_iptv/state/live_providers.dart';
import 'package:broken_iptv/state/series_providers.dart';
import 'package:broken_iptv/state/vod_providers.dart';

/// Repository che contano le chiamate: quello che interessa qui non è *cosa*
/// torna, è **se** l'aggiornamento è andato a prendere tutto.
class _FakeLive implements LiveRepository {
  int categorie = 0;
  int tutti = 0;

  /// Gancio per intervenire **mentre** un passo è in volo (serve a provare
  /// "Lascia perdere").
  void Function()? quandoScaricaTutti;

  @override
  Future<List<XtreamCategory>> getCategories() async {
    categorie++;
    return const [XtreamCategory(id: '1', name: 'Sport')];
  }

  @override
  Future<List<Channel>> getAllChannels() async {
    tutti++;
    quandoScaricaTutti?.call();
    return const [];
  }

  @override
  Future<List<Channel>> getChannels(String categoryId) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeVod implements VodRepository {
  int categorie = 0;
  int tutti = 0;

  @override
  Future<List<XtreamCategory>> getCategories() async {
    categorie++;
    return const [XtreamCategory(id: '1', name: 'Azione')];
  }

  @override
  Future<List<VodItem>> getAllItems() async {
    tutti++;
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSeries implements SeriesRepository {
  int categorie = 0;
  int tutti = 0;

  @override
  Future<List<XtreamCategory>> getCategories() async {
    categorie++;
    return const [XtreamCategory(id: '1', name: 'Drammatiche')];
  }

  @override
  Future<List<SeriesItem>> getAllItems() async {
    tutti++;
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Il pannello che risponde male: è il caso vero (irraggiungibile, credenziali
/// scadute, 458 per troppe connessioni).
class _LiveCheEsplode implements LiveRepository {
  @override
  Future<List<XtreamCategory>> getCategories() async =>
      throw Exception('Il pannello non risponde');

  @override
  Future<List<Channel>> getAllChannels() async =>
      throw Exception('Il pannello non risponde');

  @override
  Future<List<Channel>> getChannels(String categoryId) async =>
      throw Exception('Il pannello non risponde');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// L'aggiornamento della playlist deve scaldare **tutte** le liste.
///
/// Prima scaricava solo le categorie TV e il resto arrivava all'apertura della
/// sezione: era il motivo per cui la prima volta che entravi in Film o Serie
/// toccava aspettare (richiesta dell'utente, 75° giro).
void main() {
  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('broken_iptv_prefetch');
    await StorageService.init(testPath: dir.path);
  });

  tearDown(() {
    PlaybackActivity.active = false;
  });

  ({ProviderContainer container, _FakeLive live, _FakeVod vod, _FakeSeries serie})
      ambiente() {
    final live = _FakeLive();
    final vod = _FakeVod();
    final serie = _FakeSeries();
    final container = ProviderContainer(overrides: [
      liveRepositoryProvider.overrideWith((ref) async => live),
      vodRepositoryProvider.overrideWith((ref) async => vod),
      seriesRepositoryProvider.overrideWith((ref) async => serie),
    ]);
    addTearDown(container.dispose);
    return (container: container, live: live, vod: vod, serie: serie);
  }

  test('aggiornare scarica canali, film e serie, non solo le categorie TV',
      () async {
    final a = ambiente();
    await a.container.read(catalogRefreshProvider).refreshNow();
    // Il download vero prosegue in sottofondo: qui si aspetta che finisca.
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(a.live.categorie, greaterThan(0), reason: 'categorie TV');
    expect(a.live.tutti, greaterThan(0), reason: 'elenco canali');
    expect(a.vod.categorie, greaterThan(0), reason: 'categorie film');
    expect(a.vod.tutti, greaterThan(0), reason: 'elenco film');
    expect(a.serie.categorie, greaterThan(0), reason: 'categorie serie');
    expect(a.serie.tutti, greaterThan(0), reason: 'elenco serie');
  });

  test('con un video aperto non scarica niente in sottofondo', () async {
    // ⚠️ L'abbonamento consente UNA connessione: scaricare mentre si guarda
    // vuol dire schermo nero. Stessa regola del sync, stesso motivo.
    final a = ambiente();
    PlaybackActivity.active = true;

    await a.container.read(catalogRefreshProvider).refreshNow();
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(a.vod.tutti, 0, reason: 'i film non devono partire durante un video');
    expect(a.serie.tutti, 0, reason: 'né le serie');
  });

  test('l aggiornamento a mano ASPETTA: quando torna, ha gia scaricato tutto',
      () async {
    // È la condizione perché il riquadro che blocca la schermata abbia senso:
    // se `refreshNow` tornasse subito lasciando il lavoro in sottofondo, il
    // riquadro si chiuderebbe mentre l'app sta ancora scaricando — cioè
    // esattamente il "mi lagga" segnalato dall'utente.
    final a = ambiente();
    await a.container.read(catalogRefreshProvider).refreshNow();

    expect(a.vod.tutti, greaterThan(0), reason: 'i film prima di tornare');
    expect(a.serie.tutti, greaterThan(0), reason: 'le serie prima di tornare');
    expect(a.container.read(catalogRefreshingProvider).inCorso, isFalse,
        reason: 'a fine corsa lo stato deve dire che non sta più aggiornando');
  });

  group('quando va storto (83° giro)', () {
    // ⚠️ Segnalato dall'utente per conto di sua madre: «rimane bloccata sulla
    // schermata di update». Il riquadro che copre lo schermo non ha Indietro
    // né pulsanti finché non scatta la sua uscita, quindi qualunque strada in
    // cui `refreshNow` non torna — o torna lanciando — lascia una TV
    // inservibile. Qui si fissa che non succeda.
    ({ProviderContainer container, _FakeVod vod}) ambienteRotto() {
      final vod = _FakeVod();
      final container = ProviderContainer(overrides: [
        liveRepositoryProvider.overrideWith((ref) async => _LiveCheEsplode()),
        vodRepositoryProvider.overrideWith((ref) async => vod),
        seriesRepositoryProvider.overrideWith((ref) async => _FakeSeries()),
      ]);
      addTearDown(container.dispose);
      return (container: container, vod: vod);
    }

    test('un pannello che risponde male NON fa lanciare refreshNow', () async {
      final a = ambienteRotto();

      final motivo = await a.container.read(catalogRefreshProvider).refreshNow();

      expect(motivo, isNotNull, reason: 'torna il motivo, non lo lancia');
      expect(a.container.read(catalogRefreshingProvider).inCorso, isFalse,
          reason: 'e lo stato non resta appeso: se no il tasto della home '
              'gira per sempre, disabilitato');
    });

    test('nemmeno un errore fuori dalle chiamate lascia lo stato in corso',
        () async {
      // Il container buttato via mentre l'aggiornamento è in volo: leggere i
      // provider da qui in poi esplode (UnmountedRef). È la classe di errori
      // che prima usciva da `refreshNow` e saltava la chiusura del riquadro.
      final a = ambienteRotto();
      final refresher = a.container.read(catalogRefreshProvider);
      a.container.dispose();

      expect(() => refresher.refreshNow(), returnsNormally);
      expect(await refresher.refreshNow(), isNotNull);
    });

    test('"Lascia perdere" ferma i passi che devono ancora partire', () async {
      // L'utente preme il tasto mentre il primo scaricamento è già in volo:
      // quello finisce, i successivi non partono.
      final live = _FakeLive();
      final vod = _FakeVod();
      final serie = _FakeSeries();
      late final CatalogRefresh refresher;
      live.quandoScaricaTutti = () => refresher.interrompi();
      final container = ProviderContainer(overrides: [
        liveRepositoryProvider.overrideWith((ref) async => live),
        vodRepositoryProvider.overrideWith((ref) async => vod),
        seriesRepositoryProvider.overrideWith((ref) async => serie),
      ]);
      addTearDown(container.dispose);
      refresher = container.read(catalogRefreshProvider);

      await refresher.refreshNow();

      expect(live.tutti, 1, reason: 'il passo in volo arriva in fondo');
      expect(vod.tutti, 0, reason: 'i film non partono più');
      expect(serie.tutti, 0, reason: 'né le serie');
      expect(container.read(catalogRefreshingProvider).inCorso, isFalse);
    });

    test('un giro nuovo riparte pulito dopo un\'interruzione', () async {
      final a = ambiente();
      final refresher = a.container.read(catalogRefreshProvider);
      refresher.interrompi();

      await refresher.refreshNow();

      expect(refresher.interrotto, isFalse,
          reason: 'ogni aggiornamento riparte da zero');
      expect(a.vod.tutti, greaterThan(0), reason: 'e scarica davvero');
    });
  });

  test('quella automatica invece non fa aspettare', () async {
    // Se bloccasse anche quella delle 24 ore, l'app si inchioderebbe da sola
    // all'avvio senza che nessuno abbia chiesto niente.
    final a = ambiente();
    await a.container.read(catalogRefreshProvider).refreshNow(inSottofondo: true);

    expect(a.vod.tutti, 0, reason: 'torna prima di scaricare il resto');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(a.vod.tutti, greaterThan(0), reason: 'ma il resto arriva lo stesso');
  });
}
