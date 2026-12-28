import 'storage_service.dart';
import 'sync_tombstones.dart';

/// Le impostazioni che seguono l'utente su tutti i suoi dispositivi. Stanno in
/// `prefs` come le altre, con accanto l'ora dell'ultima modifica.
///
/// ⚠️ Fuori apposta il volume e la modalità TV/telefono: dipendono da dove
/// guardi, non da chi sei.
abstract final class SyncedSettings {
  static const aspect = 'default_aspect';
  static const subtitles = 'subtitles_enabled';
  static const skipSeconds = 'skip_seconds';
  static const subtitleLanguage = 'subtitle_language';

  /// L'impronta del PIN degli Adulti, mai il PIN.
  static const adultPin = 'adult_pin';

  static const keys = [aspect, subtitles, skipSeconds, subtitleLanguage, adultPin];

  static String _atKey(String key) => 'sync_at:$key';

  /// Un valore del tipo sbagliato romperebbe chi lo legge a ogni avvio.
  static bool accepts(String key, Object? value) => switch (key) {
        aspect || subtitleLanguage || adultPin => value is String,
        subtitles => value is bool,
        skipSeconds => value is num,
        _ => false,
      };

  static Object? value(String key) => StorageService.prefsBox.get(key);

  /// Zero per ciò che è stato scelto prima che si sincronizzasse.
  static int updatedAt(String key) =>
      (StorageService.prefsBox.get(_atKey(key)) as num?)?.toInt() ?? 0;

  static Future<void> put(String key, Object value, {int? atMs}) async {
    final prefs = StorageService.prefsBox;
    final at = atMs ?? SyncTombstones.stamp(SyncTombstones.settings, key, updatedAt(key));
    SyncTombstones.clear(SyncTombstones.settings, key);
    // In memoria valgono subito tutte e due: si aspetta solo il disco.
    await Future.wait([prefs.put(key, value), prefs.put(_atKey(key), at)]);
  }

  static Future<void> remove(String key, {int? atMs}) async {
    final prefs = StorageService.prefsBox;
    if (SyncTombstones.syncing) {
      SyncTombstones.mark(SyncTombstones.settings, key,
          atMs ?? SyncTombstones.stamp(SyncTombstones.settings, key, updatedAt(key)));
    }
    await Future.wait([prefs.delete(key), prefs.delete(_atKey(key))]);
  }
}
