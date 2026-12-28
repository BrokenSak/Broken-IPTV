import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/data/models/xtream_profile.dart';
import 'package:broken_iptv/data/repositories/sync_repository.dart';
import 'package:broken_iptv/data/services/secure_credentials_service.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/data/services/sync_merge.dart';
import 'package:broken_iptv/data/services/sync_service.dart';
import 'package:broken_iptv/data/services/synced_settings.dart';
import 'package:broken_iptv/state/adult_lock_provider.dart';
import 'package:broken_iptv/state/player_settings_providers.dart';
import 'package:broken_iptv/state/profile_providers.dart';
import 'package:broken_iptv/state/sync_providers.dart';

class _Server extends SyncService {
  Map<String, dynamic>? blob;
  int version = 0, pushes = 0;

  @override
  Future<SyncSnapshot?> fetch({required String endpoint, required String code, String? known}) async =>
      blob == null ? null : SyncSnapshot(blob: blob!, etag: '"$version"');

  @override
  Future<Map<String, dynamic>?> fetchLegacy(
          {required String endpoint, required String code}) async =>
      null;

  @override
  Future<void> push({
    required String endpoint,
    required String code,
    required Map<String, dynamic> blob,
    required String? etag,
  }) async {
    if (etag != (this.blob == null ? null : '"$version"')) throw const SyncConflictException();
    pushes++;
    version++;
    this.blob = (jsonDecode(jsonEncode(blob)) as Map).cast<String, dynamic>();
  }
}

/// Il contenuto del disco di un dispositivo: qui ce n'è uno solo, e per farne
/// parlare due si scambia.
typedef _Disk = List<Map<dynamic, dynamic>>;

void main() {
  const code = 'ABCDEFGHJKLM';
  late _Server server;
  late ProviderContainer app;
  final boxes = [
    () => StorageService.profilesBox,
    () => StorageService.credentialsBox,
    () => StorageService.prefsBox,
    () => StorageService.tombstonesBox,
    () => StorageService.favoritesBox,
    () => StorageService.watchProgressBox,
  ];

  void start() {
    app = ProviderContainer(overrides: [
      syncServiceProvider.overrideWithValue(server),
      secureCredentialsServiceProvider.overrideWithValue(SecureCredentialsService(null)),
    ]);
  }

  /// Spegne questo dispositivo e accende l'altro; ritorna il disco del primo.
  Future<_Disk> swap([_Disk? other]) async {
    app.dispose();
    final saved = [for (final b in boxes) Map.of(b().toMap())];
    for (final (i, b) in boxes.indexed) {
      await b().clear();
      if (other == null) continue;
      for (final e in other[i].entries) {
        await b().put(e.key, e.value);
      }
    }
    start();
    return saved;
  }

  SyncNotifier sync() => app.read(syncProvider.notifier);
  List<XtreamProfile> playlists() => app.read(profilesProvider);
  Future<void> add(String id,
          {String host = 'http://tv.example:8080',
          String user = 'mario',
          String? password = 'segreta',
          String name = 'Casa'}) =>
      app.read(profilesProvider.notifier).upsert(
          XtreamProfile(id: id, name: name, host: host, username: user),
          password: password);
  String? passwordOf(String id) => SecureCredentialsService(null).localPassword(id);

  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('broken_iptv_sync_all');
    await StorageService.init(testPath: dir.path);
  });

  setUp(() async {
    for (final b in boxes) {
      await b().clear();
    }
    server = _Server();
    start();
    addTearDown(() => app.dispose());
  });

  test('dispositivo nuovo: col codice arrivano playlist, password e impostazioni', () async {
    await add('telefono');
    await app.read(playerSettingsProvider.notifier).setSkipSeconds(30);
    app.read(adultLockProvider.notifier).setPin('1234');
    app.read(playerSettingsProvider.notifier).setVolume(40);
    sync().setCode(code);
    await sync().syncNow();

    await swap();
    expect(playlists(), isEmpty);
    sync().setCode(code);
    await sync().syncNow();

    final p = playlists().single;
    expect((p.name, p.host, p.username), ('Casa', 'http://tv.example:8080', 'mario'));
    expect(p.id, isNot('telefono'));
    expect(passwordOf(p.id), 'segreta');
    expect(app.read(playerSettingsProvider).skipSeconds, 30);
    expect(app.read(playerSettingsProvider).volume, 100, reason: 'il volume è del dispositivo');
    expect(app.read(adultLockProvider).locked, isTrue);
    expect(app.read(adultLockProvider.notifier).unlock('1234'), isTrue);
  });

  test('stessa playlist già su tutti e due: resta una sola', () async {
    await add('telefono');
    sync().setCode(code);
    await sync().syncNow();
    await swap();
    await add('tv', host: 'http://TV.example:8080/', name: 'Salotto');
    sync().setCode(code);
    await sync().syncNow();
    expect(playlists().map((p) => p.id), ['tv']);
  });

  test('password diverse: due playlist, nessuna sovrascritta', () async {
    await add('telefono', password: 'nuova');
    sync().setCode(code);
    await sync().syncNow();
    await swap();
    await add('tv', password: 'vecchia');
    sync().setCode(code);
    await sync().syncNow();
    expect(playlists(), hasLength(2));
    expect(passwordOf('tv'), 'vecchia');
  });

  test('modifica e poi eliminazione arrivano di là', () async {
    await add('telefono');
    sync().setCode(code);
    await sync().syncNow();
    final phone = await swap();
    sync().setCode(code);
    await sync().syncNow();
    final id = playlists().single.id;
    final tv = await swap(phone);

    await Future<void>.delayed(const Duration(milliseconds: 5));
    await add('telefono', host: 'http://nuovo.example:80', password: 'cambiata');
    await sync().syncNow();
    final phone2 = await swap(tv);
    await sync().syncNow();
    expect(playlists().single.id, id, reason: 'la stessa, non una in più');
    expect(playlists().single.host, 'http://nuovo.example:80');
    expect(passwordOf(id), 'cambiata');

    await Future<void>.delayed(const Duration(milliseconds: 5));
    await app.read(profilesProvider.notifier).remove(id);
    await sync().syncNow();
    await swap(phone2);
    await sync().syncNow();
    expect(playlists(), isEmpty);
    expect(passwordOf('telefono'), isNull);
  });

  test('tolta PRIMA di inserire il codice: agli altri resta', () async {
    await add('telefono');
    sync().setCode(code);
    await sync().syncNow();
    final phone = await swap();

    sync().setCode('MNPQRSTUVWXY');
    await add('tv');
    SyncRepository().readLocal();
    await app.read(profilesProvider.notifier).remove('tv');
    sync().setCode(code);
    await sync().syncNow();
    expect(playlists(), hasLength(1), reason: 'arriva quella del telefono');

    await swap(phone);
    await sync().syncNow();
    expect(playlists().single.id, 'telefono');
  });

  test('un 1.18 riscrive senza playlist: tornano al giro dopo', () async {
    await add('telefono');
    sync().setCode(code);
    await sync().syncNow();
    server.blob!
      ..remove('playlists')
      ..remove('settings');
    server.version++;
    await sync().syncNow();
    expect(playlists(), hasLength(1));
    expect(server.blob!['playlists'], hasLength(1));
  });

  test('a regime non scrive più niente', () async {
    await add('telefono');
    await app.read(playerSettingsProvider.notifier).setSkipSeconds(60);
    sync().setCode(code);
    await sync().syncNow();
    await swap();
    sync().setCode(code);
    await sync().syncNow();
    final before = server.pushes;
    await sync().syncNow();
    await sync().syncIfChanged();
    expect(server.pushes, before);
    expect(syncFingerprint(SyncRepository().readLocal()),
        syncFingerprint(SyncBlob.fromJson(server.blob!)));
  });

  test('un valore assurdo dal server non rompe le impostazioni', () async {
    server.blob = {
      'v': 1,
      'settings': {
        SyncedSettings.subtitles: {'value': 'sì', 'updatedAt': 9},
        'futura': {'value': 1, 'updatedAt': 9},
      },
      'playlists': {
        'k': {'updatedAt': 9},
      },
    };
    sync().setCode(code);
    await sync().syncNow();
    expect(app.read(syncProvider).truth, SyncTruth.attiva);
    expect(app.read(playerSettingsProvider).subtitlesEnabled, isFalse);
    expect(playlists(), isEmpty);
  });
}
