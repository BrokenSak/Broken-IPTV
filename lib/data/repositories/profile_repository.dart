import 'package:uuid/uuid.dart';

import '../models/xtream_profile.dart';
import '../services/catalog_cache.dart';
import '../services/playlist_scope.dart';
import '../services/secure_credentials_service.dart';
import '../services/storage_service.dart';
import '../services/sync_tombstones.dart';

class ProfileRepository {
  ProfileRepository(this._credentials);

  final SecureCredentialsService _credentials;
  final _uuid = const Uuid();

  List<XtreamProfile> getAll() {
    return StorageService.profilesBox.values
        .map(XtreamProfile.fromMap)
        .toList(growable: false);
  }

  String newId() => _uuid.v4();

  Future<void> save(XtreamProfile profile, {String? password}) async {
    final key = StorageService.profilesBox.get(profile.id)?['syncKey'] as String?;
    final scoped = profile.copyWith(
      scope: PlaylistScope.of(profile),
      // Il modulo costruisce il profilo da capo e non la conosce.
      syncKey: key,
      updatedAt: _stamp(profile.id, key),
    );
    await StorageService.profilesBox.put(profile.id, scoped.toMap());
    if (password != null && password.isNotEmpty) {
      await _credentials.savePassword(profile.id, password);
    }
  }

  Future<void> delete(String id) async {
    final key = StorageService.profilesBox.get(id)?['syncKey'] as String?;
    if (key != null && SyncTombstones.syncing) {
      SyncTombstones.mark(SyncTombstones.playlists, key, _stamp(id, key));
    }
    await StorageService.profilesBox.delete(id);
    await _credentials.deletePassword(id);
    // Una lista M3U ha dentro utente e password a ogni riga.
    await CatalogCache.of(id).clear();
  }

  static int _stamp(String id, String? key) => SyncTombstones.stamp(
      SyncTombstones.playlists, key ?? '', StorageService.profilesBox.get(id)?['updatedAt']);

  Future<String?> getPassword(String id) => _credentials.getPassword(id);
}
