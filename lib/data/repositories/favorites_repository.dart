import '../models/favorite_item.dart';
import '../services/playlist_scope.dart';
import '../services/storage_service.dart';
import '../services/sync_tombstones.dart';

class FavoritesRepository {
  List<FavoriteItem> getAll() {
    final scope = PlaylistScope.current;
    final box = StorageService.favoritesBox;
    // In ordine di aggiunta: il box li tiene per numero, cioè a caso.
    return [
      for (final k in box.keys)
        if (PlaylistScope.owns(k, scope)) FavoriteItem.fromMap(box.get(k)!),
    ]..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
  }

  bool isFavorite(FavoriteType type, String id) {
    return StorageService.favoritesBox.containsKey(PlaylistScope.key('${type.name}:$id'));
  }

  /// Stamped with "now" and any pending tombstone dropped: both are what let
  /// the cross-device sync tell this add apart from an older removal.
  Future<void> add(FavoriteItem item) {
    final key = PlaylistScope.key(item.key);
    final stamped = item.stamped(_stamp(key));
    SyncTombstones.clear(SyncTombstones.favorites, key);
    return StorageService.favoritesBox.put(key, stamped.toMap());
  }

  Future<void> remove(FavoriteType type, String id) {
    final key = PlaylistScope.key('${type.name}:$id');
    SyncTombstones.mark(SyncTombstones.favorites, key, _stamp(key));
    return StorageService.favoritesBox.delete(key);
  }

  static int _stamp(String key) => SyncTombstones.stamp(
      SyncTombstones.favorites, key, StorageService.favoritesBox.get(key)?['updatedAt']);

  Future<void> toggle(FavoriteItem item) async {
    if (isFavorite(item.type, item.id)) {
      await remove(item.type, item.id);
    } else {
      await add(item);
    }
  }
}
