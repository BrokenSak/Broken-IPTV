import 'dart:math';

import 'package:clock/clock.dart';

import 'storage_service.dart';

/// Records *when* something was deleted, so the deletion can travel between
/// devices. Deleting a row from a box only removes it here: without a
/// tombstone the next sync would see the other device's copy as "an entry we
/// don't have yet" and put it straight back.
///
/// Writes are fire-and-forget on purpose — the caller already awaited the box
/// write that matters, and Hive applies values to memory synchronously.
class SyncTombstones {
  static const favorites = 'fav';
  static const progress = 'prog';
  static const playlists = 'list';
  static const settings = 'set';

  /// C'è un codice: solo allora togliere una playlist o un'impostazione vale
  /// anche per gli altri dispositivi.
  static bool get syncing => StorageService.prefsBox.get('sync_code') != null;

  static String _key(String section, String key) => '$section:$key';

  static void mark(String section, String key, int atMs) {
    StorageService.tombstonesBox.put(_key(section, key), atMs);
  }

  /// L'ora da dare a ciò che si cambia qui: adesso, ma sempre dopo l'ultima
  /// versione conosciuta di quella voce ([stored] è la sua ora).
  ///
  /// ⚠️ Vince la modifica più recente: con l'orologio di un altro dispositivo
  /// avanti di un'ora, per un'ora quello che fai qui verrebbe annullato.
  static int stamp(String section, String key, Object? stored, {int? now}) {
    final last = max((stored as num?)?.toInt() ?? 0, at(section, key) ?? 0);
    return max(now ?? clock.now().millisecondsSinceEpoch, last + 1);
  }

  /// The item is back (re-added): drop its tombstone or the next merge would
  /// see a removal newer than nothing and delete it again.
  static void clear(String section, String key) {
    StorageService.tombstonesBox.delete(_key(section, key));
  }

  /// When this key was deleted here, null if it wasn't.
  static int? at(String section, String key) =>
      StorageService.tombstonesBox.get(_key(section, key));

  /// Deleted keys of one section with their timestamps.
  static Map<String, int> all(String section) {
    final prefix = '$section:';
    final out = <String, int>{};
    for (final k in StorageService.tombstonesBox.keys) {
      final key = k.toString();
      if (!key.startsWith(prefix)) continue;
      final at = StorageService.tombstonesBox.get(key);
      if (at != null) out[key.substring(prefix.length)] = at;
    }
    return out;
  }

  /// Drops tombstones of [section] whose key is not in [keep] (they aged out
  /// of the merged blob).
  static void retainOnly(String section, Set<String> keep) {
    final prefix = '$section:';
    final doomed = <String>[];
    for (final k in StorageService.tombstonesBox.keys) {
      final key = k.toString();
      if (key.startsWith(prefix) && !keep.contains(key.substring(prefix.length))) {
        doomed.add(key);
      }
    }
    StorageService.tombstonesBox.deleteAll(doomed);
  }
}
