// Più dispositivi veri (archivi e app ciascuno i suoi) attorno allo stesso server.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/core/playback_activity.dart';
import 'package:broken_iptv/data/models/favorite_item.dart';
import 'package:broken_iptv/data/models/watch_progress.dart';
import 'package:broken_iptv/data/repositories/favorites_repository.dart';
import 'package:broken_iptv/data/repositories/sync_repository.dart';
import 'package:broken_iptv/data/repositories/watch_progress_repository.dart';
import 'package:broken_iptv/data/services/sync_merge.dart';
import 'package:broken_iptv/data/services/synced_settings.dart';
import 'package:broken_iptv/state/adult_lock_provider.dart';
import 'package:broken_iptv/state/favorites_providers.dart';
import 'package:broken_iptv/state/player_settings_providers.dart';
import 'package:broken_iptv/state/profile_providers.dart';
import 'package:broken_iptv/state/watch_progress_providers.dart';

import 'sync_bench.dart';

const _rai = FavoriteItem(type: FavoriteType.live, id: '7', name: 'Rai 1');

WatchProgress _film(String id, int positionMs, {int? at}) => WatchProgress(
  kind: WatchKind.vod,
  vodId: id,
  seriesId: null,
  episodeId: null,
  episodeLabel: null,
  name: 'Film $id',
  imageUrl: null,
  url: 'http://h/$id.mkv',
  positionMs: positionMs,
  durationMs: 7200000,
  updatedAt: at ?? DateTime.now().millisecondsSinceEpoch,
);

void main() {
  late Server server;
  setUp(() => server = Server());

  group('riavvio', () {
    test('doppione eliminato senza rete, poi riavvio: non deve tornare', () async {
      final tv = await Dispositivo.nuovo('tv', server);
      await tv.scrivi('buona', password: 'nuova');
      await tv.scrivi('doppione', password: 'vecchia');
      await tv.collega();
      expect(tv.playlist, hasLength(2));

      server.offline = true;
      await attimo();
      await tv.elimina('doppione');
      await tv.sincronizza();
      expect(tv.playlist, hasLength(1));
      await tv.riavvia();
      server.offline = false;
      await tv.sincronizza();
      expect(tv.playlist.map((p) => p.id), [
        'buona',
      ], reason: 'lapidi rimaste: ${tv.tombstones.toMap()}');
    });

    test(
      'eliminata e sincronizzata, un 1.18 riscrive, riavvio: non deve tornare',
      () async {
        final tv = await Dispositivo.nuovo('tv', server);
        await tv.scrivi('buona', password: 'nuova');
        await tv.scrivi('doppione', password: 'vecchia');
        await tv.collega();
        final pc = await Dispositivo.nuovo('pc', server);
        await pc.collega();
        expect(pc.playlist, hasLength(2));

        await attimo();
        await tv.elimina('doppione');
        await tv.sincronizza();
        // La 1.18 riscrive senza le sezioni che non conosce.
        server.blob()!
          ..remove('playlists')
          ..remove('settings');
        server.versions[codice] = server.versions[codice]! + 1;
        await tv.riavvia();
        await pc.sincronizza();
        await tv.sincronizza();
        await pc.sincronizza();
        expect(
          tv.playlist,
          hasLength(1),
          reason: 'sul dispositivo dove è stata eliminata',
        );
        expect(pc.playlist, hasLength(1));
      },
    );

    test('PIN tolto senza rete, poi riavvio: non deve tornare', () async {
      final tv = await Dispositivo.nuovo('tv', server);
      await tv.scrivi('casa');
      tv.app.read(adultLockProvider.notifier).setPin('1234');
      await tv.collega();
      expect(tv.app.read(adultLockProvider).hasPin, isTrue);

      server.offline = true;
      await attimo();
      tv.prendi();
      tv.app.read(adultLockProvider.notifier).removePin();
      await tv.sincronizza();
      await tv.riavvia();
      server.offline = false;
      await tv.sincronizza();
      expect(
        tv.app.read(adultLockProvider).hasPin,
        isFalse,
        reason: 'lapidi rimaste: ${tv.tombstones.toMap()}',
      );
    });
  });

  test('la playlist in uso non deve cambiare quando ne arriva un\'altra', () async {
    // L'ordine degli id è casuale: una prova sola passerebbe una volta su due.
    var cambiate = 0;
    const giri = 12;
    for (var i = 0; i < giri; i++) {
      server = Server();
      final tel = await Dispositivo.nuovo('telefono', server);
      await tel.scrivi('t1', name: 'Casa');
      await tel.collega();
      final tv = await Dispositivo.nuovo('tv', server);
      await tv.collega();
      final prima = tv.app.read(selectedProfileIdProvider);
      expect(tv.playlist.single.name, 'Casa');

      await tel.scrivi('t2', name: 'Prova', user: 'luigi', password: 'altra');
      await tel.sincronizza();
      await tv.sincronizza();
      expect(tv.playlist, hasLength(2));
      if (tv.app.read(selectedProfileIdProvider) != prima) cambiate++;
      tel.chiudi();
      tv.chiudi();
    }
    expect(cambiate, 0, reason: 'cambiata da sola $cambiate volte su $giri');
  });

  group('codice inserito dove c\'era già qualcosa', () {
    test('preferito tolto PRIMA di collegarsi: agli altri deve restare', () async {
      final papa = await Dispositivo.nuovo('papà', server);
      await papa.scrivi('p');
      await FavoritesRepository().add(_rai);
      await WatchProgressRepository().save(_film('9', 3600000));
      await papa.collega();

      final mamma = await Dispositivo.nuovo('mamma', server);
      await mamma.scrivi('m');
      await attimo();
      await FavoritesRepository().add(_rai);
      await FavoritesRepository().remove(FavoriteType.live, '7');
      await WatchProgressRepository().remove('vod:9');
      await mamma.collega();

      await papa.sincronizza();
      papa.prendi();
      expect(
        FavoritesRepository().getAll(),
        hasLength(1),
        reason: 'il preferito di papà',
      );
      expect(
        WatchProgressRepository().get('vod:9')?.positionMs,
        3600000,
        reason: 'il film a metà di papà',
      );
    });

    test('password vecchia riscritta a mano: non deve coprire quella nuova', () async {
      final tel = await Dispositivo.nuovo('telefono', server);
      await tel.scrivi('t', password: 'vecchia');
      await tel.collega();
      await attimo();
      await tel.scrivi('t', password: 'nuova');
      await tel.sincronizza();
      expect(tel.password('t'), 'nuova');

      // TV nuova: la scrive coi dati di una volta, non va, allora mette il codice.
      await attimo();
      final tv = await Dispositivo.nuovo('tv', server);
      await tv.scrivi('v', password: 'vecchia');
      await tv.collega();
      await tel.sincronizza();
      expect(tel.password('t'), 'nuova', reason: 'sul telefono funzionava');
      final sulServer = [
        for (final e in server.section('playlists').values) (e as Map)['password'],
      ];
      expect(sulServer, contains('nuova'), reason: 'rimaste solo: $sulServer');
    });
  });

  test('abbonamento cambiato, poi riaggiunto quello di prima: sono due', () async {
    final tel = await Dispositivo.nuovo('telefono', server);
    await tel.scrivi('uno', user: 'mario');
    await tel.collega();
    await attimo();
    await tel.scrivi('uno', user: 'luigi');
    await tel.sincronizza();
    await attimo();
    await tel.scrivi('due', user: 'mario');
    await tel.sincronizza();

    final tv = await Dispositivo.nuovo('tv', server);
    await tv.collega();
    expect(tv.playlist.map((p) => p.username).toSet(), {'mario', 'luigi'});

    await attimo();
    await tel.elimina('uno');
    await tel.sincronizza();
    expect(tel.playlist.single.username, 'mario');
    await tv.sincronizza();
    expect(tv.playlist.single.username, 'mario');
  });

  test('PIN diversi di prima della 1.19: ognuno tiene il suo, finché non lo cambia', () async {
    Future<Dispositivo> conPin(String nome, String pin) async {
      final d = await Dispositivo.nuovo(nome, server);
      await d.scrivi('casa');
      d.app.read(adultLockProvider.notifier).setPin(pin);
      await d.prefs.delete('sync_at:${SyncedSettings.adultPin}');
      await d.collega();
      return d;
    }

    bool apre(Dispositivo d, String pin) {
      d.prendi();
      return d.app.read(adultLockProvider.notifier).check(pin);
    }

    final tel = await conPin('telefono', '1234');
    final tv = await conPin('tv', '5678');
    await tel.sincronizza();
    await tv.sincronizza();
    expect(apre(tel, '1234') && apre(tv, '5678'), isTrue);

    tel.prendi();
    tel.app.read(adultLockProvider.notifier).setPin('9999');
    await tel.sincronizza();
    await tv.sincronizza();
    expect(apre(tv, '9999'), isTrue);
  });

  group('orologi sfasati (l\'altro dispositivo è avanti di un\'ora)', () {
    const ora = 3600000;
    int now() => DateTime.now().millisecondsSinceEpoch;

    Future<Dispositivo> tvConDatiDalFuturo() async {
      final tv = await Dispositivo.nuovo('tv', server);
      await tv.scrivi('casa');
      await FavoritesRepository().add(_rai);
      await WatchProgressRepository().save(_film('9', 60000));
      await tv.collega();
      // Come se li avesse scritti per ultimo un dispositivo un'ora avanti.
      for (final s in ['playlists', 'favorites', 'progress']) {
        for (final e in server.section(s).values) {
          (e as Map)['updatedAt'] = now() + ora;
        }
      }
      server.versions[codice] = server.versions[codice]! + 1;
      await tv.sincronizza();
      return tv;
    }

    test('tolgo un preferito: non deve tornare', () async {
      final tv = await tvConDatiDalFuturo();
      await FavoritesRepository().remove(FavoriteType.live, '7');
      await tv.sincronizza();
      tv.prendi();
      expect(FavoritesRepository().getAll(), isEmpty);
    });

    test('cambio la password: non deve tornare la vecchia', () async {
      final tv = await tvConDatiDalFuturo();
      await tv.scrivi('casa', password: 'nuova');
      await tv.sincronizza();
      expect(tv.password('casa'), 'nuova');
    });

    test('vado avanti col film: non deve tornare indietro', () async {
      final tv = await tvConDatiDalFuturo();
      await WatchProgressRepository().save(_film('9', 5000000));
      await tv.sincronizza();
      tv.prendi();
      expect(WatchProgressRepository().get('vod:9')!.positionMs, 5000000);
    });

    test('elimino la playlist: non deve tornare', () async {
      final tv = await tvConDatiDalFuturo();
      await tv.elimina('casa');
      await tv.sincronizza();
      expect(tv.playlist, isEmpty);
    });

    test('eliminata altrove, la riscrivo: non deve sparire', () async {
      final tv = await tvConDatiDalFuturo();
      for (final k in server.section('playlists').keys.toList()) {
        (server.blob()!['playlists'] as Map)[k] = {
          'deleted': true,
          'updatedAt': now() + ora,
        };
      }
      server.versions[codice] = server.versions[codice]! + 1;
      await tv.sincronizza();
      expect(tv.playlist, isEmpty);
      await tv.scrivi('casa2');
      await tv.sincronizza();
      expect(tv.playlist, hasLength(1));
    });
  });

  group('quando si manda', () {
    late Dispositivo tv;
    Future<void> collegata(WidgetTester tester) async {
      tv = (await tester.runAsync(() => Dispositivo.nuovo('tv', server)))!;
      await tv.scrivi('casa');
      await tv.collega();
      addTearDown(() {
        PlaybackActivity.active = false;
        tv.chiudi();
      });
    }

    Future<void> preferito(String id) => FavoritesRepository().add(
      FavoriteItem(type: FavoriteType.live, id: id, name: 'Canale $id'),
    );
    int inviati() => server.section('favorites').length;

    testWidgets('frenato dall\'invio di poco prima, ci riprova da solo', (tester) async {
      await collegata(tester);
      await preferito('1');
      await tv.sync.syncIfChanged();
      expect(inviati(), 1);

      await tester.pump(const Duration(seconds: 5));
      await preferito('2');
      await tv.sync.syncIfChanged();
      expect(inviati(), 1, reason: 'sono passati solo 5 secondi');
      await tester.pump(const Duration(seconds: 40));
      expect(inviati(), 2);

      final prima = server.fetches;
      await tester.pump(const Duration(minutes: 5));
      expect(server.fetches, prima, reason: 'finito: nessun timer che gira a vuoto');
    });

    testWidgets('uscendo si manda subito, anche durante un film', (tester) async {
      await collegata(tester);
      await preferito('1');
      await tv.sync.syncIfChanged();
      await preferito('2');
      PlaybackActivity.active = true;
      tv.sync.touched();
      await tester.pump(const Duration(minutes: 2));
      expect(inviati(), 1, reason: 'finché il film va non si tocca la rete');

      await tv.sync.syncIfChanged(leaving: true);
      expect(inviati(), 2);
    });

    testWidgets('uscendo con un giro in corso, dopo si manda anche il resto', (
      tester,
    ) async {
      await collegata(tester);
      server.gate = Completer();
      final giro = tv.sync.syncNow();
      await tester.pump();
      final uscita = tv.sync.syncIfChanged(leaving: true);
      server.gate!.complete();
      server.gate = null;
      await giro;
      // Scritto quando il primo giro aveva già letto.
      await preferito('1');
      await uscita;
      expect(inviati(), 1);
    });

    testWidgets('niente di nuovo: non si riscarica, ma una novità arriva', (
      tester,
    ) async {
      await collegata(tester);
      await tv.sincronizza(); // da qui si conosce la versione del server
      await tv.sincronizza();
      expect(server.unchanged, 1);

      server.blob()!['favorites'] = {
        'x|live:9': {..._rai.stamped(5).toMap(), 'updatedAt': 5},
      };
      server.versions[codice] = server.versions[codice]! + 1;
      await tv.sincronizza();
      expect(server.unchanged, 1);
      expect(tv.favorites.containsKey('x|live:9'), isTrue);

      // Cambiato qui: si manda, anche se di là non è cambiato niente.
      await tv.sincronizza();
      await preferito('1');
      await tv.sincronizza();
      expect(inviati(), 2);
    });

    testWidgets('ciò che arriva uguale non fa rileggere niente', (tester) async {
      await collegata(tester);
      var riletti = 0;
      tv.app.listen(favoritesProvider, (_, _) => riletti++);
      tv.app.listen(watchProgressProvider, (_, _) => riletti++);
      tv.app.listen(profilesProvider, (_, _) => riletti++);
      (server.blob()!['settings'] as Map)['skip_seconds'] = {'value': 60, 'updatedAt': 9};
      server.versions[codice] = server.versions[codice]! + 1;
      await tv.sincronizza();
      await tester.pump();
      expect(tv.app.read(playerSettingsProvider).skipSeconds, 60);
      expect(riletti, 0);
    });
  });

  test('a regime due dispositivi hanno la stessa impronta', () async {
    final a = await Dispositivo.nuovo('a', server);
    await a.scrivi('a1');
    await a.collega();
    final b = await Dispositivo.nuovo('b', server);
    await b.scrivi('b1');
    await b.collega();
    await a.sincronizza();
    a.prendi();
    final fa = syncFingerprint(SyncRepository().readLocal());
    b.prendi();
    expect(syncFingerprint(SyncRepository().readLocal()), fa);
  });
}
