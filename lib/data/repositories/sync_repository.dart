import 'dart:math';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:hive_ce_flutter/hive_ce_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/stable_hash.dart';
import '../models/xtream_profile.dart';
import '../services/catalog_cache.dart';
import '../services/playlist_scope.dart';
import '../services/secure_credentials_service.dart';
import '../services/storage_service.dart';
import '../services/sync_merge.dart';
import '../services/sync_tombstones.dart';
import '../services/synced_settings.dart';

/// Cosa ha cambiato qui una sincronizzazione, per rileggere solo quello.
class SyncApplied {
  bool favorites = false;
  bool progress = false;
  bool playlists = false;

  /// È cambiato l'indirizzo o l'utente di una playlist: i cataloghi salvati non
  /// valgono più.
  bool catalogs = false;
  bool settings = false;
  bool pin = false;
}

/// The Hive side of the sync: turns the local boxes into a [SyncBlob] and
/// writes a merged blob back. All the decision-making lives in
/// `sync_merge.dart` (pure); this file only moves data.
class SyncRepository {
  SyncRepository([SecureCredentialsService? credentials])
      : _credentials = credentials ?? SecureCredentialsService(null);

  final SecureCredentialsService _credentials;

  /// Local state as the sync sees it: every stored entry, plus one tombstone
  /// per thing the user deleted here.
  ///
  /// Le playlist nuove prendono la loro chiave solo sapendo cosa c'è di là
  /// ([remote]): senza, si legge e basta.
  SyncBlob readLocal([SyncBlob? remote]) => SyncBlob(
        favorites: _readSection(
          StorageService.favoritesBox.toMap(),
          SyncTombstones.all(SyncTombstones.favorites),
        ),
        progress: _readSection(
          StorageService.watchProgressBox.toMap(),
          SyncTombstones.all(SyncTombstones.progress),
        ),
        playlists: _readPlaylists(remote),
        settings: _readSettings(),
      );

  /// Le playlist di qui, una per chiave.
  ///
  /// ⚠️ La chiave nasce da utente, server **e password**: due dispositivi con lo
  /// stesso abbonamento si riconoscono, ma se le password non coincidono restano
  /// due playlist. Meglio un doppione da togliere a mano che la password
  /// vecchia di un dispositivo copiata sopra a quella giusta degli altri.
  static String _newKey(XtreamProfile p, String password) {
    final uri = Uri.tryParse(p.host);
    final where = p.isM3u ? p.m3uUrl!.trim() : '${uri?.host}:${uri?.port}';
    // L'ambito non basta a dire l'utente: cambiandolo resta quello di prima.
    return stableHash(
        '${PlaylistScope.of(p)}|${p.username.trim().toLowerCase()}|$where|$password');
  }

  /// La chiave è già di una playlist nata dagli stessi dati e poi cambiata.
  bool _taken(String key, XtreamProfile p, String password) =>
      StorageService.profilesBox.values.map(XtreamProfile.fromMap).any((other) {
        if (other.id == p.id || other.syncKey != key) return false;
        final theirs = other.isM3u ? '' : _credentials.localPassword(other.id);
        return theirs != null && _newKey(other, theirs) != _newKey(p, password);
      });

  Map<String, XtreamProfile> _localPlaylists([SyncBlob? remote]) {
    final out = <String, XtreamProfile>{};
    for (final row in StorageService.profilesBox.values.toList()) {
      var p = XtreamProfile.fromMap(row);
      if (p.syncKey == null) {
        final password = p.isM3u ? '' : _credentials.localPassword(p.id);
        if (password == null) continue;
        var key = _newKey(p, password);
        while (_taken(key, p, password)) {
          key = stableHash('$key+');
        }
        // Riscritta dopo averla tolta da qui: deve restare, anche se l'altro
        // dispositivo ha l'orologio avanti.
        final gone = SyncTombstones.at(SyncTombstones.playlists, key) ?? -1;
        // La chiave è l'impronta dei dati di partenza: se di là c'è già, magari
        // con la password poi cambiata, quelli scritti qui non sono più nuovi.
        final there = remote?.playlists[key];
        final known = there != null && !there.deleted && there.updatedAt > gone;
        p = p.copyWith(
          syncKey: key,
          scope: PlaylistScope.of(p),
          updatedAt: known ? 0 : max(p.updatedAt, gone + 1),
        );
        if (remote != null) StorageService.profilesBox.put(p.id, p.toMap());
      }
      final twin = out[p.syncKey!];
      if (twin == null || p.updatedAt > twin.updatedAt) out[p.syncKey!] = p;
    }
    return out;
  }

  Map<String, SyncEntry> _readPlaylists([SyncBlob? remote]) {
    final out = <String, SyncEntry>{
      for (final t in SyncTombstones.all(SyncTombstones.playlists).entries)
        t.key: SyncEntry.tombstone(t.value),
    };
    for (final MapEntry(:key, value: p) in _localPlaylists(remote).entries) {
      final password = p.isM3u ? null : _credentials.localPassword(p.id);
      // Senza password altrove non servirebbe: si aspetta di averla.
      if (!p.isM3u && password == null) continue;
      out[key] = SyncEntry(updatedAt: p.updatedAt, data: {
        ...p.toMap()
          ..remove('id')
          ..remove('syncKey'),
        'password': ?password,
      });
    }
    return out;
  }

  static Map<String, SyncEntry> _readSettings() => {
        for (final t in SyncTombstones.all(SyncTombstones.settings).entries)
          t.key: SyncEntry.tombstone(t.value),
        for (final key in SyncedSettings.keys)
          if (SyncedSettings.value(key) case final value?)
            key: SyncEntry(
              updatedAt: SyncedSettings.updatedAt(key),
              data: {'value': value, 'updatedAt': SyncedSettings.updatedAt(key)},
            ),
      };

  static Map<String, SyncEntry> _readSection(
    Map<dynamic, dynamic> box,
    Map<String, int> tombstones,
  ) {
    final out = <String, SyncEntry>{};
    for (final e in box.entries) {
      final value = e.value;
      if (value is! Map) continue;
      final data = <String, dynamic>{
        for (final f in value.entries) f.key.toString(): f.value,
      };
      final at = (data['updatedAt'] as num?)?.toInt() ?? 0;
      data['updatedAt'] = at;
      out[e.key.toString()] = SyncEntry(updatedAt: at, data: data);
    }
    for (final t in tombstones.entries) {
      // A tombstone always wins over a stale row: if both exist, the row was
      // deleted from the box and only a race could leave it behind.
      out[t.key] = SyncEntry.tombstone(t.value);
    }
    return out;
  }

  /// Applies the merge result to the boxes.
  ///
  /// ⚠️ An entry changed here while the merge was being written is left alone:
  /// it is newer than what was merged, and the next sync carries it. Otherwise
  /// a sync started just before pressing play could rewind the resume point.
  ///
  /// ⚠️ Si scrive e si segnala solo ciò che cambia: far rileggere tutto a ogni
  /// giro farebbe ripartire un altro invio, e così per sempre.
  Future<SyncApplied> applyMerged(SyncBlob merged) async {
    final applied = SyncApplied();
    applied.favorites = await _applySection(
      StorageService.favoritesBox,
      merged.favorites,
      SyncTombstones.favorites,
    );
    applied.progress = await _applySection(
      StorageService.watchProgressBox,
      merged.progress,
      SyncTombstones.progress,
    );
    await _applyPlaylists(merged.playlists, applied);
    await _applySettings(merged.settings, applied);
    return applied;
  }

  Future<void> _applyPlaylists(Map<String, SyncEntry> section, SyncApplied applied) async {
    final liveTombstones = <String>{};
    final now = _readPlaylists();
    for (final MapEntry(:key, value: entry) in section.entries) {
      final mine = now[key];
      if (mine != null && mine.updatedAt > entry.updatedAt) {
        if (mine.deleted) liveTombstones.add(key);
        continue;
      }
      final local = _localPlaylists()[key];
      if (entry.deleted) {
        liveTombstones.add(key);
        SyncTombstones.mark(SyncTombstones.playlists, key, entry.updatedAt);
        if (local == null) continue;
        await StorageService.profilesBox.delete(local.id);
        await _credentials.deletePassword(local.id);
        // Una lista M3U ha dentro utente e password a ogni riga.
        await CatalogCache.of(local.id).clear();
        applied.playlists = true;
        continue;
      }
      SyncTombstones.clear(SyncTombstones.playlists, key);
      final data = entry.data!;
      if (mine != null && !mine.deleted && sameSyncEntry(mine, entry)) continue;
      final id = local?.id ?? const Uuid().v4();
      final XtreamProfile next;
      try {
        next = XtreamProfile.fromMap({...data, 'id': id, 'syncKey': key});
      } on TypeError {
        continue;
      }
      // La password prima: appena compare la playlist parte la richiesta.
      final password = data['password'];
      final samePassword =
          password is! String || password == _credentials.localPassword(id);
      // Diversa solo per campi che questa versione non conosce.
      if (samePassword && mapEquals(local?.toMap(), next.toMap())) continue;
      if (!samePassword) await _credentials.savePassword(id, password);
      await StorageService.profilesBox.put(id, next.toMap());
      applied.playlists = true;
      applied.catalogs |= local != null &&
          (local.kind != next.kind ||
              local.host != next.host ||
              local.username != next.username ||
              local.m3uUrl != next.m3uUrl ||
              local.epgUrl != next.epgUrl);
    }
    SyncTombstones.retainOnly(SyncTombstones.playlists, liveTombstones);
  }

  static Future<void> _applySettings(
    Map<String, SyncEntry> section,
    SyncApplied applied,
  ) async {
    final liveTombstones = <String>{};
    final now = _readSettings();
    for (final MapEntry(:key, value: entry) in section.entries) {
      final mine = now[key];
      if (mine != null && mine.updatedAt > entry.updatedAt) {
        if (mine.deleted) liveTombstones.add(key);
        continue;
      }
      if (entry.deleted) liveTombstones.add(key);
      if (mine != null && sameSyncEntry(mine, entry)) continue;
      // Due PIN messi quando ancora non si sincronizzavano: nessuno dei due è
      // più nuovo, e cambiarlo di nascosto chiuderebbe fuori chi lo usa.
      if (key == SyncedSettings.adultPin && mine != null && entry.updatedAt == 0) continue;
      if (entry.deleted) {
        await SyncedSettings.remove(key, atMs: entry.updatedAt);
      } else {
        final value = entry.data!['value'];
        if (!SyncedSettings.accepts(key, value)) continue;
        await SyncedSettings.put(key, value as Object, atMs: entry.updatedAt);
      }
      if (key == SyncedSettings.adultPin) {
        applied.pin = true;
      } else {
        applied.settings = true;
      }
    }
    SyncTombstones.retainOnly(SyncTombstones.settings, liveTombstones);
  }

  static Future<bool> _applySection(
    Box<Map> box,
    Map<String, SyncEntry> section,
    String tombstoneSection,
  ) async {
    var changed = false;
    final liveTombstones = <String>{};
    for (final e in section.entries) {
      final row = box.get(e.key);
      final localAt = row != null
          ? (row['updatedAt'] as num?)?.toInt() ?? 0
          : SyncTombstones.at(tombstoneSection, e.key) ?? 0;
      if (localAt > e.value.updatedAt) {
        if (row == null) liveTombstones.add(e.key);
        continue;
      }
      if (e.value.deleted) {
        liveTombstones.add(e.key);
        SyncTombstones.mark(tombstoneSection, e.key, e.value.updatedAt);
        if (row == null) continue;
        await box.delete(e.key);
      } else {
        SyncTombstones.clear(tombstoneSection, e.key);
        if (mapEquals(row, e.value.data)) continue;
        await box.put(e.key, e.value.data!);
      }
      changed = true;
    }
    // Tombstones the merge pruned (too old) must go too, or they'd keep
    // deleting an entry that everyone has since forgotten about.
    SyncTombstones.retainOnly(tombstoneSection, liveTombstones);
    return changed;
  }
}
