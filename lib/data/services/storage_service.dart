import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:hive_ce_flutter/hive_ce_flutter.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/build_channel.dart';
import '../../core/portable.dart';
import 'playlist_scope.dart';

/// Thin wrapper around the local Hive boxes used across the app.
/// Boxes hold plain Map data — no generated type adapters needed.
class StorageService {
  static const profilesBoxName = 'profiles';
  static const prefsBoxName = 'prefs';
  static const favoritesBoxName = 'favorites';
  static const watchProgressBoxName = 'watch_progress';
  static const credentialsBoxName = 'credentials';
  static const catalogCacheBoxName = 'catalog_cache';
  static const downloadsBoxName = 'downloads';
  static const tombstonesBoxName = 'sync_tombstones';
  static const adultBoxName = 'adult_flags';

  static late Box<Map> profilesBox;
  static late Box prefsBox;
  static late Box<Map> favoritesBox;
  static late Box<Map> watchProgressBox;

  /// Offline downloads metadata (see DownloadItem). The media files live on the
  /// filesystem; this box only tracks their state/progress/paths.
  static late Box<Map> downloadsBox;

  /// Raw catalog responses (see CatalogCache). Lazy: payloads can be several
  /// MB per profile, so they are read from disk on demand, never kept in RAM.
  static late LazyBox<Map> catalogCacheBox;

  /// When a favourite or a "continua a guardare" entry was deleted, keyed
  /// `fav:<key>` / `prog:<key>` → epoch ms. Without these a removal would be
  /// undone by the first device that still has the item (see [SyncTombstones]).
  static late Box<int> tombstonesBox;

  /// Verdetto "è roba per adulti" per i singoli film/serie/canali salvati qui,
  /// keyed `vod:<id>` / `series:<id>` / `live:<id>` (vedi [AdultMemory]). Serve
  /// perché l'elenco dei porno arriva dalla rete secondi dopo il disegno della
  /// schermata: senza memoria, Preferiti e Continua a guardare partirebbero
  /// vuoti a ogni avvio.
  static late Box<bool> adultBox;

  /// Reliable local store for profile passwords (obfuscated). Kept in Hive
  /// because flutter_secure_storage has proven unreliable across platforms for
  /// this app (Windows backward-compat, and v10 failing to read back on some
  /// Android devices) — see [SecureCredentialsService].
  static late Box<String> credentialsBox;

  /// [testPath] lets tests point Hive at a plain temp directory instead of
  /// going through [Hive.initFlutter], which needs path_provider's platform
  /// channel and isn't available in a widget-test host.
  static Future<void> init({String? testPath}) async {
    if (testPath != null) {
      Hive.init(testPath);
    } else {
      // ⚠️ La copia di prova scrive in una sottocartella sua: su Windows le due
      // copie condividono la cartella, e senza questo aprirebbe i box di quella
      // vera (playlist, codice di sincronizzazione, preferiti).
      if (Platform.isWindows) {
        Hive.init(await _windowsDirectory());
      } else {
        await Hive.initFlutter(kDataSubdirectory);
      }
    }
    profilesBox = await Hive.openBox<Map>(profilesBoxName);
    prefsBox = await Hive.openBox(prefsBoxName);
    favoritesBox = await Hive.openBox<Map>(favoritesBoxName);
    watchProgressBox = await Hive.openBox<Map>(watchProgressBoxName);
    credentialsBox = await Hive.openBox<String>(credentialsBoxName);
    catalogCacheBox = await Hive.openLazyBox<Map>(catalogCacheBoxName);
    downloadsBox = await Hive.openBox<Map>(downloadsBoxName);
    tombstonesBox = await Hive.openBox<int>(tombstonesBoxName);
    adultBox = await Hive.openBox<bool>(adultBoxName);
    await PlaylistScope.adoptLegacy();
  }

  /// Scrive su disco quello che è ancora in volo.
  static Future<void> flush() => Future.wait([
        profilesBox.flush(),
        prefsBox.flush(),
        favoritesBox.flush(),
        watchProgressBox.flush(),
        credentialsBox.flush(),
        catalogCacheBox.flush(),
        downloadsBox.flush(),
        tombstonesBox.flush(),
        adultBox.flush(),
      ]);

  static const _boxNames = [
    profilesBoxName,
    prefsBoxName,
    favoritesBoxName,
    watchProgressBoxName,
    credentialsBoxName,
    catalogCacheBoxName,
    downloadsBoxName,
    tombstonesBoxName,
    adultBoxName,
  ];

  /// `%APPDATA%`, non più Documenti: quella cartella spesso la sincronizza
  /// OneDrive, che così si prendeva anche le password della playlist (e teneva
  /// aperti i file mentre l'app li scriveva).
  ///
  /// ⚠️ La portatile esce subito: non deve toccare i dati della copia installata.
  static Future<String> _windowsDirectory() async {
    final portable = Portable.dataPath;
    if (portable != null) return portable;
    String of(Directory d) => kDataSubdirectory == null
        ? d.path
        : '${d.path}${Platform.pathSeparator}$kDataSubdirectory';
    final target = of(await getApplicationSupportDirectory());
    await moveBoxes(from: of(await getApplicationDocumentsDirectory()), to: target);
    return target;
  }

  /// Sposta i box da una cartella all'altra, una volta sola.
  ///
  /// ⚠️ Prima si copia tutto, poi si cancella: un file bloccato a metà lascia
  /// l'originale dov'è e l'app riprova al prossimo avvio, invece di partire
  /// senza playlist.
  @visibleForTesting
  static Future<void> moveBoxes({required String from, required String to}) async {
    final sep = Platform.pathSeparator;
    await Directory(to).create(recursive: true);
    final done = File('$to${sep}spostato');
    if (await done.exists()) return;
    final old = [
      for (final name in _boxNames) File('$from$sep$name.hive'),
    ].where((f) => f.existsSync()).toList();
    for (final f in old) {
      await f.copy('$to$sep${f.uri.pathSegments.last}');
    }
    await done.create();
    for (final f in old) {
      for (final leftover in [f, File(f.path.replaceFirst(RegExp(r'hive$'), 'lock'))]) {
        try {
          if (await leftover.exists()) await leftover.delete();
        } catch (_) {}
      }
    }
  }
}
