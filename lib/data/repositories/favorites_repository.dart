import '../models/favorite_item.dart';
import '../services/playlist_scope.dart';
import '../services/storage_service.dart';
import '../services/sync_tombstones.dart';

class FavoritesRepository {
  List<FavoriteItem> getAll() {
    final scope = PlaylistScope.current;
    final box = StorageService.favoritesBox;
    return [
      for (final k in box.keys)
        if (PlaylistScope.owns(k, scope)) FavoriteItem.fromMap(box.get(k)!),
    ];
  }

  bool isFavorite(FavoriteType type, String id) {
    return StorageService.favoritesBox.containsKey(PlaylistScope.key('${type.name}:$id'));
  }

  /// Stamped with "now" and any pending tombstone dropped: both are what let
  /// the cross-device sync tell this add apart from an older removal.
  Future<void> add(FavoriteItem item) {
    final key = PlaylistScope.key(item.key);
    SyncTombstones.clear(SyncTombstones.favorites, key);
    final stamped = item.stamped(DateTime.now().millisecondsSinceEpoch);
    return StorageService.favoritesBox.put(key, stamped.toMap());
  }

  Future<void> remove(FavoriteType type, String id) {
    final key = PlaylistScope.key('${type.name}:$id');
    SyncTombstones.mark(SyncTombstones.favorites, key);
    return StorageService.favoritesBox.delete(key);
  }

  Future<void> toggle(FavoriteItem item) async {
    if (isFavorite(item.type, item.id)) {
      await remove(item.type, item.id);
    } else {
      await add(item);
    }
  }
}
