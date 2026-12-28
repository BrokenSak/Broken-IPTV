// Prova casuale: N dispositivi fanno cose a caso, poi si sincronizzano tutti.
// Alla fine devono avere lo stesso contenuto, e nessuna modifica deve essere
// stata annullata da qualcosa che chi l'ha fatta aveva già visto.
//
// Per una prova lunga: GIRI=400 flutter test test/sync_random_test.dart
import 'dart:io';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/data/models/favorite_item.dart';
import 'package:broken_iptv/data/models/watch_progress.dart';
import 'package:broken_iptv/data/models/xtream_profile.dart';
import 'package:broken_iptv/data/repositories/favorites_repository.dart';
import 'package:broken_iptv/data/repositories/sync_repository.dart';
import 'package:broken_iptv/data/repositories/watch_progress_repository.dart';
import 'package:broken_iptv/data/services/playlist_scope.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/data/services/sync_merge.dart';
import 'package:broken_iptv/data/services/synced_settings.dart';
import 'package:broken_iptv/state/adult_lock_provider.dart';
import 'package:broken_iptv/state/player_settings_providers.dart';
import 'package:broken_iptv/state/profile_providers.dart';
import 'package:broken_iptv/state/sync_providers.dart';

import 'sync_bench.dart';

class Conf {
  const Conf({
    this.sfasati = false,
    this.riavvii = false,
    this.vecchia118 = false,
    this.accendiSpegni = false,
    this.intreccio = false,
    this.giorni = false,
    this.collegatiSubito = true,
    this.dispositivi = 3,
    this.passi = 14,
  });
  final bool sfasati,
      riavvii,
      vecchia118,
      accendiSpegni,
      intreccio,
      giorni,
      collegatiSubito;
  final int dispositivi, passi;
}

/// Una versione di una voce: chi l'ha scritta, e quale aveva davanti.
class Versione {
  Versione(
    this.id,
    this.chiave,
    this.padre,
    this.dove,
    this.testo,
    this.quando, {
    this.cancella = false,
  });
  final int id, quando;
  String chiave;
  final Versione? padre;
  final String dove, testo;
  final bool cancella;
  bool superata = false;

  /// Tolta qui a sincronizzazione spenta: può sparire o tornare, va bene uguale.
  bool abbandonata = false;
  String? credenziali;

  /// Quando è arrivata sul server.
  int? spedita;
}

class Esito {
  Esito(this.seme, this.problemi, this.storia);
  final int seme;
  final List<String> problemi;
  final List<String> storia;
}

const _film = ['1', '2', '3'];
const _host = ['http://a.tv:80', 'http://b.tv:80'];
const _utenti = ['mario', 'luigi'];
const _pw = ['p1', 'p2', 'p3'];

/// L'ora secondo il dispositivo che sta agendo.
late DateTime Function() _ora;

Future<Esito> giro(int seme, Conf conf) =>
    withClock(Clock(() => _ora()), () => _giro(seme, conf));

Future<Esito> _giro(int seme, Conf conf) async {
  final r = Random(seme);
  var t = 1800000000000;
  final server = Server();
  final dev = <Dispositivo>[];
  final scarto = <String, int>{};
  final storia = <String>[];
  final problemi = <String>[];
  late Dispositivo qui;
  _ora = () => DateTime.fromMillisecondsSinceEpoch(t + (scarto[qui.nome] ?? 0));
  void dice(String s) => storia.add('${(t - 1800000000000) ~/ 1000}s ${qui.nome}: $s');

  // Playlist scritte due volte uguali sullo stesso dispositivo: caso a parte.
  final doppioni = <String>{};
  void cercaDoppioni() {
    final viste = <String>{};
    for (final p in qui.profiles.values) {
      final k = p['syncKey'] as String?;
      if (k != null && !viste.add(k)) doppioni.add(k);
    }
  }

  // (sezione|chiave|updatedAt) -> versione
  final versioni = <String, Versione>{};
  // Playlist che non hanno ancora la chiave: dispositivo/id -> versione, ora.
  final provvisorie = <String, (Versione, Object?)>{};
  void assegnate() {
    for (final id in provvisorie.keys.toList()) {
      final [dove, riga] = id.split('/');
      if (dove != qui.nome) continue;
      final row = qui.profiles.get(riga);
      final (v, at) = provvisorie[id]!;
      if (row != null && row['syncKey'] == null) continue;
      provvisorie.remove(id);
      if (row == null) continue;
      v.chiave = 'list|${row['syncKey']}';
      if (row['updatedAt'] == at) {
        versioni.putIfAbsent('${v.chiave}|$at', () => v);
      }
    }
  }

  var n = 0;

  SyncBlob blob() {
    qui.prendi();
    // A sincronizzazione spenta l'app non legge, e quindi non assegna la chiave.
    final senza = qui.app.read(syncProvider).code != null
        ? const <Object?>[]
        : [
            for (final e in qui.profiles.toMap().entries)
              if (e.value['syncKey'] == null) e.key,
          ];
    final righe = {
      for (final k in senza) k: {...qui.profiles.get(k)!},
    };
    final b = SyncRepository().readLocal();
    for (final e in righe.entries) {
      qui.profiles.put(e.key, e.value);
    }
    return b;
  }

  Map<String, SyncEntry> sezione(SyncBlob b, String s) => switch (s) {
    'fav' => b.favorites,
    'prog' => b.progress,
    'list' => b.playlists,
    _ => b.settings,
  };

  /// Registra ciò che un'operazione ha cambiato: ogni voce nuova o diversa ha
  /// come padre quella che c'era prima.
  Future<void> op(String testo, Future<void> Function() f) async {
    t += 1 + r.nextInt(5000);
    qui.prendi();
    final prima = blob();
    final righePrima = {
      for (final e in qui.profiles.toMap().entries) '${e.key}': {...e.value},
    };
    dice(testo);
    await f();
    final dopo = blob();
    cercaDoppioni();
    for (final s in ['fav', 'prog', 'list', 'set']) {
      final a = sezione(prima, s), b = sezione(dopo, s);
      for (final k in {...a.keys, ...b.keys}) {
        final x = a[k], y = b[k];
        // Senza chiave salvata l'identità è la riga, non la chiave provvisoria.
        if (s == 'list' &&
            !qui.profiles.values.any((p) => p['syncKey'] == k) &&
            !righePrima.values.any((p) => p['syncKey'] == k)) {
          continue;
        }
        if (y == null) {
          versioni['$s|$k|${x!.updatedAt}']?.abbandonata = true;
          continue;
        }
        if (x != null && sameSyncEntry(x, y)) continue;
        final padre = x == null ? null : versioni['$s|$k|${x.updatedAt}'];
        final v = Versione(n++, '$s|$k', padre, qui.nome, testo, t, cancella: y.deleted);
        versioni['$s|$k|${y.updatedAt}'] = v;
        if (s == 'list' && !y.deleted) {
          v.credenziali =
              '${y.data!['username']}@${y.data!['host']}/${y.data!['password']}';
        }
      }
    }
    for (final e in qui.profiles.toMap().entries) {
      if (e.value['syncKey'] != null) continue;
      final id = '${qui.nome}/${e.key}', at = e.value['updatedAt'];
      if (provvisorie[id]?.$2 == at) continue;
      provvisorie[id] = (
        Versione(n++, '?', provvisorie[id]?.$1, qui.nome, testo, t)
          ..credenziali =
              '${e.value['username']}@${e.value['host']}/${qui.password('${e.key}')}',
        at,
      );
    }
  }

  Future<void> sync({bool atteso = true}) async {
    qui.prendi();
    if (qui.app.read(syncProvider).code == null) return;
    await qui.app.read(syncProvider.notifier).syncNow();
    assegnate();
    cercaDoppioni();
    for (final e in server.section('playlists').entries) {
      versioni['list|${e.key}|${(e.value as Map)['updatedAt']}']?.spedita ??= t;
    }
    if (atteso && !server.offline && !server.pushFails) {
      final tr = qui.app.read(syncProvider).truth;
      if (tr != SyncTruth.attiva) problemi.add('${qui.nome}: sincronizzazione $tr');
    }
  }

  for (var i = 0; i < conf.dispositivi; i++) {
    final d = await Dispositivo.nuovo('D$i', server);
    dev.add(d);
    scarto[d.nome] = conf.sfasati ? [0, 3600000, -3600000, 600000][r.nextInt(4)] : 0;
    qui = d;
    if (conf.collegatiSubito) d.sync.setCode(codice);
  }
  if (conf.sfasati) storia.add('scarti: $scarto');

  Future<void> aCaso() async {
    qui.prendi();
    final app = qui.app;
    final liste = app.read(profilesProvider);
    final scelta = r.nextInt(100);
    if (liste.isEmpty || scelta < 14) {
      final h = _host[r.nextInt(_host.length)],
          u = _utenti[r.nextInt(_utenti.length)],
          p = _pw[r.nextInt(_pw.length)];
      final id = app.read(profileRepositoryProvider).newId();
      await op('aggiunge $u@$h/$p', () async {
        await app
            .read(profilesProvider.notifier)
            .upsert(
              XtreamProfile(id: id, name: 'n${n + 1}', host: h, username: u),
              password: p,
            );
        app.read(selectedProfileIdProvider.notifier).select(id);
      });
    } else if (scelta < 24) {
      final p = liste[r.nextInt(liste.length)];
      final pw = _pw[r.nextInt(_pw.length)];
      final h = r.nextBool() ? p.host : _host[r.nextInt(_host.length)];
      await op('modifica ${p.name} (${p.username}@${p.host}) -> $h/$pw', () async {
        // Come fa il modulo.
        await app
            .read(profilesProvider.notifier)
            .upsert(
              XtreamProfile(
                id: p.id,
                name: 'n${n + 1}',
                host: h,
                username: p.username,
                scope: PlaylistScope.of(p),
              ),
              password: pw,
            );
      });
    } else if (scelta < 32) {
      final p = liste[r.nextInt(liste.length)];
      await op(
        'elimina ${p.name} (${p.username}@${p.host}/${qui.password(p.id)})',
        () => app.read(profilesProvider.notifier).remove(p.id),
      );
    } else if (scelta < 36) {
      final p = liste[r.nextInt(liste.length)];
      dice('mette in uso ${p.name}');
      app.read(selectedProfileIdProvider.notifier).select(p.id);
    } else if (scelta < 52) {
      final id = _film[r.nextInt(_film.length)];
      final c = FavoritesRepository().isFavorite(FavoriteType.vod, id);
      await op(
        '${c ? 'toglie' : 'mette'} preferito $id',
        () => FavoritesRepository().toggle(
          FavoriteItem(type: FavoriteType.vod, id: id, name: 'v$n'),
        ),
      );
    } else if (scelta < 66) {
      final id = _film[r.nextInt(_film.length)];
      final c = WatchProgressRepository().get('vod:$id');
      if (c != null && r.nextInt(4) == 0) {
        await op(
          'toglie da Continua $id',
          () => WatchProgressRepository().remove('vod:$id'),
        );
      } else {
        final pos = 10000 + r.nextInt(7000000);
        await op(
          'guarda $id fino a ${pos ~/ 1000}s',
          () => WatchProgressRepository().save(
            WatchProgress(
              kind: WatchKind.vod,
              vodId: id,
              seriesId: null,
              episodeId: null,
              episodeLabel: null,
              name: 'v$n',
              imageUrl: null,
              url: 'http://h/$id.mkv',
              positionMs: pos,
              durationMs: 7200000,
              updatedAt: clock.now().millisecondsSinceEpoch,
            ),
          ),
        );
      }
    } else if (scelta < 74) {
      final v = kSkipOptions[r.nextInt(3)];
      await op(
        'salto $v',
        () => app.read(playerSettingsProvider.notifier).setSkipSeconds(v),
      );
    } else if (scelta < 80) {
      final c = app.read(adultLockProvider).hasPin;
      await op(c ? 'toglie il PIN' : 'mette il PIN', () async {
        c
            ? app.read(adultLockProvider.notifier).removePin()
            : app.read(adultLockProvider.notifier).setPin('${1000 + r.nextInt(9000)}');
      });
    }
  }

  for (var passo = 0; passo < conf.passi; passo++) {
    qui = dev[r.nextInt(dev.length)];
    t += r.nextInt(120000);
    if (conf.giorni && r.nextInt(6) == 0) {
      final g = 1 + r.nextInt(70);
      t += g * 86400000;
      storia.add('… passano $g giorni');
    }
    final tipo = r.nextInt(100);
    if (tipo < 58) {
      await aCaso();
    } else if (tipo < 88) {
      final guasto = r.nextInt(8);
      server.offline = guasto == 0;
      server.pushFails = guasto == 1;
      dice(
        'sincronizza${guasto == 0
            ? ' (senza rete)'
            : guasto == 1
            ? ' (invio fallito)'
            : ''}',
      );
      if (conf.intreccio && r.nextBool()) {
        final f = sync(atteso: false);
        final attese = r.nextInt(120);
        for (var i = 0; i < attese; i++) {
          await null;
        }
        dice('   …e intanto');
        await aCaso();
        await f;
      } else {
        await sync();
      }
      server.offline = server.pushFails = false;
    } else if (tipo < 92 && conf.riavvii) {
      dice('riavvia l\'app');
      await qui.riavvia();
    } else if (tipo < 95 && conf.vecchia118 && server.blob() != null) {
      storia.add('un 1.18 riscrive senza playlist e impostazioni');
      server.blob()!
        ..remove('playlists')
        ..remove('settings');
      server.versions[codice] = server.versions[codice]! + 1;
    } else if (conf.accendiSpegni) {
      qui.prendi();
      if (qui.app.read(syncProvider).code == null) {
        dice('inserisce il codice');
        for (final v in versioni.values) {
          if (v.dove == qui.nome && v.cancella) v.abbandonata = true;
        }
        qui.sync.setCode(codice);
        await sync();
      } else {
        dice('spegne la sincronizzazione');
        qui.sync.disable();
      }
    }
  }

  // Tutti in linea finché nessuno ha più niente da dire.
  storia.add('— tutti si sincronizzano —');
  for (final d in dev) {
    qui = d;
    d.prendi();
    if (d.app.read(syncProvider).code == null) {
      for (final v in versioni.values) {
        if (v.dove == d.nome && v.cancella) v.abbandonata = true;
      }
      d.sync.setCode(codice);
    }
  }
  var fermo = false;
  for (var g = 0; g < 12 && !fermo; g++) {
    final prima = server.pushes;
    for (final d in dev) {
      qui = d;
      t += 40000;
      await sync();
    }
    fermo = server.pushes == prima;
    final s = syncFingerprint(SyncBlob.fromJson(server.blob() ?? const {}));
    for (final d in dev) {
      qui = d;
      if (syncFingerprint(blob()) != s) fermo = false;
    }
  }
  if (!fermo) problemi.add('non si ferma mai: continuano a riscriversi');

  // Stesso contenuto ovunque.
  final finali = <SyncBlob>[];
  for (final d in dev) {
    qui = d;
    finali.add(blob());
  }
  final server0 = SyncBlob.fromJson(server.blob() ?? const {});
  for (final (i, b) in finali.indexed) {
    if (syncFingerprint(b) != syncFingerprint(finali[0])) {
      problemi.add('D0 e D$i hanno contenuti diversi');
    }
    if (syncFingerprint(b) != syncFingerprint(server0)) {
      problemi.add('D$i diverso dal server');
    }
  }

  for (final v in versioni.values) {
    // Una rimozione più vecchia di 60 giorni si può dimenticare: accettato.
    if (v.abbandonata || (v.cancella && t - v.quando > 59 * 86400000)) continue;
    for (var p = v.padre; p != null; p = p.padre) {
      p.superata = true;
    }
  }

  // Niente di ciò che è rimasto deve essere una versione già superata.
  for (final s in ['fav', 'prog', 'list', 'set']) {
    final sez = sezione(finali[0], s);
    final chiavi = {
      ...sez.keys,
      for (final v in versioni.values)
        if (v.chiave.startsWith('$s|')) v.chiave.substring(s.length + 1),
    };
    for (final k in chiavi) {
      if (s == 'list' && doppioni.contains(k)) continue;
      final e = sez[k];
      final foglie = [
        for (final v in versioni.values)
          if (v.chiave == '$s|$k' && !v.superata) v,
      ];
      if (e == null) {
        if (foglie.isNotEmpty &&
            foglie.every((v) => !v.cancella && !v.abbandonata) &&
            !conf.giorni) {
          problemi.add(
            '$s|$k SPARITA: nessuno l\'ha tolta (${foglie.map((v) => v.testo)})',
          );
        }
        continue;
      }
      final v = versioni['$s|$k|${e.updatedAt}'];
      if (v != null &&
          v.superata &&
          !(s == 'list' &&
              foglie.any((f) => !f.cancella && f.credenziali == v.credenziali))) {
        problemi.add(
          '$s|$k: è rimasta "${v.testo}" di ${v.dove}, già superata da '
          '${foglie.map((f) => '"${f.testo}" di ${f.dove}').join(', ')}',
        );
      }
      // Una password cambiata con Modifica, e già arrivata agli altri, non deve
      // finire sotto quella vecchia riscritta a mano altrove.
      if (v != null &&
          s == 'list' &&
          v.padre == null &&
          !v.cancella &&
          !versioni.values.any((x) => x.chiave == v.chiave && x.cancella)) {
        for (final f in foglie) {
          if (f.padre != null &&
              f.spedita != null &&
              f.spedita! < (v.spedita ?? t) &&
              !f.cancella &&
              f.credenziali != v.credenziali &&
              !sez.values.any(
                (e) =>
                    !e.deleted &&
                    '${e.data!['username']}@${e.data!['host']}/${e.data!['password']}' ==
                        f.credenziali,
              )) {
            problemi.add(
              'COPERTA $s|$k: "${f.testo}" di ${f.dove} persa sotto '
              '"${v.testo}" di ${v.dove}',
            );
          }
        }
      }
    }
  }

  // Chi legge dagli archivi vede ciò che vede la sincronizzazione.
  for (final d in dev) {
    qui = d;
    d.prendi();
    // Quelle senza chiave sono doppioni scritti a mano, che restano qui.
    final viste = {
      for (final p in StorageService.profilesBox.values) ?p['syncKey'],
    }.length;
    final vive = blob().playlists.values.where((e) => !e.deleted).length;
    if (viste != vive) {
      problemi.add('${d.nome}: $viste playlist in elenco, $vive sincronizzate');
    }
    for (final k in SyncedSettings.keys) {
      final e = blob().settings[k];
      final v = SyncedSettings.value(k);
      if ((e == null || e.deleted) != (v == null)) {
        problemi.add('${d.nome}: $k incoerente');
      }
    }
  }
  for (final d in dev) {
    d.chiudi();
  }
  return Esito(seme, problemi, storia);
}

Future<void> prova(String nome, Conf conf, {int? giri}) async {
  final quanti = giri ?? int.tryParse(Platform.environment['GIRI'] ?? '') ?? 40;
  final male = <Esito>[];
  for (var s = 0; s < quanti; s++) {
    final e = await giro(s, conf);
    if (e.problemi.isNotEmpty) male.add(e);
  }
  // ignore: avoid_print
  print('### $nome: ${male.length} giri con problemi su $quanti');
  if (male.isEmpty) return;
  final tipi = <String, int>{};
  for (final e in male) {
    for (final p in e.problemi) {
      final tipo = p.replaceAll(RegExp(r'[0-9a-f]{16}|D\d|\d+'), '#');
      final breve = tipo.length > 60 ? tipo.substring(0, 60) : tipo;
      tipi[breve] = (tipi[breve] ?? 0) + 1;
    }
  }
  // ignore: avoid_print
  print(
    (tipi.entries.toList()..sort((a, b) => b.value - a.value))
        .take(14)
        .map((e) => '   ${e.value} × ${e.key}')
        .join('\n'),
  );
  male.sort((a, b) => a.storia.length - b.storia.length);
  for (final e in male.take(int.tryParse(Platform.environment['MOSTRA'] ?? '') ?? 3)) {
    // ignore: avoid_print
    print(
      '--- seme ${e.seme}\n  ${e.storia.join('\n  ')}\n  => ${e.problemi.join('\n  => ')}',
    );
  }
  fail('$nome: ${male.length}/$quanti');
}

void main() {
  const lungo = Timeout(Duration(minutes: 4));
  test('base', () => prova('base', const Conf()), timeout: lungo);
  test('base lunga', () => prova('base lunga', const Conf(passi: 40)), timeout: lungo);
  test(
    'intreccio',
    () => prova('intreccio', const Conf(intreccio: true)),
    timeout: lungo,
  );
  test('riavvii', () => prova('riavvii', const Conf(riavvii: true)), timeout: lungo);
  test('1.18', () => prova('1.18', const Conf(vecchia118: true)), timeout: lungo);
  test('sfasati', () => prova('sfasati', const Conf(sfasati: true)), timeout: lungo);
  test(
    'accendi e spegni',
    () => prova('accendi e spegni', const Conf(accendiSpegni: true)),
    timeout: lungo,
  );
  test(
    'non collegati subito',
    () => prova('non collegati', const Conf(collegatiSubito: false, accendiSpegni: true)),
    timeout: lungo,
  );
  test('giorni', () => prova('giorni', const Conf(giorni: true)), timeout: lungo);
}
