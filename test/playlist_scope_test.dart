import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/data/models/favorite_item.dart';
import 'package:broken_iptv/data/models/watch_progress.dart';
import 'package:broken_iptv/data/models/xtream_profile.dart';
import 'package:broken_iptv/data/repositories/sync_repository.dart';
import 'package:broken_iptv/data/services/playlist_scope.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/data/services/sync_merge.dart';
import 'package:broken_iptv/state/favorites_providers.dart';
import 'package:broken_iptv/state/profile_providers.dart';
import 'package:broken_iptv/state/watch_progress_providers.dart';

import 'profile_flow_test.dart' show FakeSecureCredentialsService;

XtreamProfile _x(String id, String user, {String host = 'http://a.tv'}) =>
    XtreamProfile(id: id, name: id, host: host, username: user);

const _film = FavoriteItem(type: FavoriteType.vod, id: '123', name: 'Film');

WatchProgress _seen(String id) => WatchProgress.watched(
    kind: WatchKind.vod, vodId: id, name: id, url: 'http://h/$id.mkv', updatedAt: 1);

void main() {
  late ProviderContainer container;

  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('broken_iptv_scope');
    await StorageService.init(testPath: dir.path);
  });

  setUp(() async {
    for (final box in [
      StorageService.prefsBox,
      StorageService.profilesBox,
      StorageService.favoritesBox,
      StorageService.watchProgressBox,
      StorageService.tombstonesBox,
      StorageService.downloadsBox,
    ]) {
      await box.clear();
    }
    container = ProviderContainer(overrides: [
      secureCredentialsServiceProvider.overrideWithValue(FakeSecureCredentialsService()),
    ]);
    addTearDown(container.dispose);
  });

  test('i preferiti restano in ordine di aggiunta', () async {
    final favorites = container.read(favoritesProvider.notifier);
    for (final id in ['900', '5', '70']) {
      await favorites.toggle(FavoriteItem(type: FavoriteType.live, id: id, name: id));
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(container.read(favoritesProvider).map((f) => f.id), ['900', '5', '70']);
  });

  test('lo stesso numero in due playlist sono due titoli diversi', () async {
    final profiles = container.read(profilesProvider.notifier);
    await profiles.upsert(_x('A', 'mario'));
    await profiles.upsert(_x('B', 'luigi'));
    final select = container.read(selectedProfileIdProvider.notifier).select;

    select('A');
    await container.read(favoritesProvider.notifier).toggle(_film);
    await container.read(watchProgressProvider.notifier).save(_seen('123'));
    select('B');
    expect(container.read(favoritesProvider), isEmpty);
    expect(container.read(watchedVodIdsProvider), isEmpty);
    select('A');
    expect(container.read(favoritesProvider).single.id, '123');
    expect(container.read(watchedVodIdsProvider), {'123'});

    // Ma la sincronizzazione porta con sé entrambe.
    select('B');
    await container.read(favoritesProvider.notifier).toggle(_film);
    expect(SyncRepository().readLocal().favorites, hasLength(2));
  });

  test('telefono e TV con lo stesso abbonamento condividono i dati', () {
    expect(PlaylistScope.of(_x('1', 'Mario')),
        PlaylistScope.of(_x('2', 'mario ', host: 'http://altro.tv:8080')));
    XtreamProfile m3u(String url) => XtreamProfile(
        id: 'm', name: 'm', host: '', username: '', kind: PlaylistKind.m3u, m3uUrl: url);
    expect(PlaylistScope.of(m3u('http://h/get.php?username=mario&password=x')),
        PlaylistScope.of(_x('1', 'mario')));
    expect(PlaylistScope.of(m3u('http://h/a.m3u')), isNot(PlaylistScope.of(m3u('http://h/b.m3u'))));
  });

  test('un rinnovo con altro utente non perde preferiti e progressi', () async {
    final profiles = container.read(profilesProvider.notifier);
    await profiles.upsert(_x('A', 'mario'));
    await container.read(favoritesProvider.notifier).toggle(_film);
    final saved = container.read(profilesProvider).single;
    await profiles.upsert(saved.copyWith(username: 'mario2026'));
    container.invalidate(favoritesProvider);
    expect(container.read(favoritesProvider), hasLength(1));
  });

  test('i dati di prima passano alla playlist in uso, una volta sola', () async {
    await StorageService.profilesBox.put('A', _x('A', 'mario').toMap());
    await StorageService.favoritesBox.put('vod:123', _film.toMap());
    await StorageService.tombstonesBox.put('fav:live:9', 77);
    await StorageService.downloadsBox.put('vod:5', {'key': 'vod:5', 'name': 'x'});

    await PlaylistScope.adoptLegacy();
    await PlaylistScope.adoptLegacy();
    final scope = PlaylistScope.current;
    expect(StorageService.favoritesBox.keys, ['$scope|vod:123']);
    expect(StorageService.tombstonesBox.toMap(), {'fav:$scope|live:9': 77});
    expect(StorageService.downloadsBox.get('$scope|vod:5')!['key'], '$scope|vod:5');
    expect(container.read(favoritesProvider).single.name, 'Film');
  });

  test('anche quelli scaricati dal vecchio formato del server', () {
    final blob = scopeLegacyBlob({
      'v': 1,
      'favorites': {'vod:1': {'updatedAt': 1}},
      'progress': {'z|vod:2': {'updatedAt': 1}},
    }, 'abc');
    expect((blob['favorites'] as Map).keys, ['abc|vod:1']);
    expect((blob['progress'] as Map).keys, ['z|vod:2']);
  });
}
