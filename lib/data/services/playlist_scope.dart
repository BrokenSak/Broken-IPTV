import '../../core/stable_hash.dart';
import '../models/xtream_profile.dart';
import 'storage_service.dart';
import 'sync_tombstones.dart';

/// Tiene separati preferiti, progressi e download di playlist diverse.
///
/// Il numero di un film vale solo dentro la sua playlist: il 123 di una è un
/// altro titolo nell'altra. Perciò le chiavi salvate portano davanti la
/// playlist — `<ambito>|vod:123` — e chi legge vede solo quelle della playlist
/// in uso.
///
/// L'ambito viene dal **nome utente** e non dall'id locale né dall'indirizzo:
/// così telefono e TV con lo stesso abbonamento ne calcolano uno uguale e la
/// sincronizzazione li unisce.
abstract final class PlaylistScope {
  static const selectedKey = 'selected_profile_id';

  static String of(XtreamProfile p) {
    final saved = p.scope;
    if (saved != null) return saved;
    if (!p.isM3u) return stableHash('x|${p.username.trim().toLowerCase()}');
    final uri = Uri.tryParse(p.m3uUrl ?? '');
    final user = uri?.queryParameters['username'] ?? '';
    return stableHash(
        user.isNotEmpty ? 'x|${user.trim().toLowerCase()}' : 'm|${uri?.host}${uri?.path}');
  }

  /// L'ambito della playlist in uso; vuoto se non ce n'è nessuna.
  static String get current {
    final box = StorageService.profilesBox;
    if (box.isEmpty) return '';
    // Con una playlist sola la scelta può non essere mai stata salvata.
    final id = StorageService.prefsBox.get(selectedKey);
    final raw = (id == null ? null : box.get(id)) ?? box.values.first;
    return of(XtreamProfile.fromMap(raw));
  }

  static String key(String key, [String? scope]) {
    final s = scope ?? current;
    return s.isEmpty ? key : '$s|$key';
  }

  /// La chiave appartiene alla playlist in uso?
  static bool owns(Object? key, String scope) =>
      scope.isEmpty ? !'$key'.contains('|') : '$key'.startsWith('$scope|');

  /// Assegna alla playlist in uso ciò che è stato salvato quando ce n'era una
  /// sola. Si può ripetere: tocca solo le chiavi senza ambito.
  static Future<void> adoptLegacy() async {
    final scope = current;
    if (scope.isEmpty) return;
    for (final box in [
      StorageService.favoritesBox,
      StorageService.watchProgressBox,
      StorageService.downloadsBox,
    ]) {
      for (final k in box.keys.where((k) => !'$k'.contains('|')).toList()) {
        final row = {...?box.get(k)};
        final scoped = key('$k', scope);
        // I download ripetono la chiave dentro la riga.
        if (row.containsKey('key')) row['key'] = scoped;
        if (!box.containsKey(scoped)) await box.put(scoped, row);
        await box.delete(k);
      }
    }
    final tombstones = StorageService.tombstonesBox;
    for (final k in tombstones.keys.where((k) => !'$k'.contains('|')).toList()) {
      final [section, ...rest] = '$k'.split(':');
      // Playlist e impostazioni non hanno ambito: cambiando chiave la loro
      // eliminazione andrebbe persa, e al riavvio tornerebbero.
      if (section != SyncTombstones.favorites && section != SyncTombstones.progress) continue;
      await tombstones.put('$section:${key(rest.join(':'), scope)}', tombstones.get(k)!);
      await tombstones.delete(k);
    }
  }
}
