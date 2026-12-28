import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_ce_flutter/hive_ce_flutter.dart';

import 'package:broken_iptv/data/models/xtream_profile.dart';
import 'package:broken_iptv/data/services/playlist_scope.dart';
import 'package:broken_iptv/data/services/secure_credentials_service.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/data/services/sync_service.dart';
import 'package:broken_iptv/state/profile_providers.dart';
import 'package:broken_iptv/state/sync_providers.dart';

/// Un server in memoria, con le versioni come quello vero, uno scompartimento
/// per codice.
class Server extends SyncService {
  final Map<String, Map<String, dynamic>> blobs = {};
  final Map<String, int> versions = {};
  int fetches = 0, unchanged = 0, pushes = 0;
  bool offline = false;
  bool pushFails = false;

  /// Trattiene le letture finché non si completa.
  Completer<void>? gate;

  Map<String, dynamic>? blob([String code = codice]) => blobs[code];

  Map<String, dynamic> section(String name, [String code = codice]) =>
      ((blobs[code]?[name] as Map?) ?? const {}).cast<String, dynamic>();

  @override
  Future<SyncSnapshot?> fetch({
    required String endpoint,
    required String code,
    String? known,
  }) async {
    if (offline) throw const SocketException('niente rete');
    fetches++;
    await gate?.future;
    final b = blobs[code];
    if (b == null) return null;
    final etag = '"${versions[code]}"';
    if (etag == known) {
      unchanged++;
      return SyncSnapshot(blob: const {}, etag: etag);
    }
    return SyncSnapshot(
      blob: (jsonDecode(jsonEncode(b)) as Map).cast<String, dynamic>(),
      etag: etag,
    );
  }

  @override
  Future<Map<String, dynamic>?> fetchLegacy({
    required String endpoint,
    required String code,
  }) async => null;

  @override
  Future<void> push({
    required String endpoint,
    required String code,
    required Map<String, dynamic> blob,
    required String? etag,
  }) async {
    if (offline || pushFails) throw const SocketException('niente rete');
    if (etag != (blobs[code] == null ? null : '"${versions[code]}"')) {
      throw const SyncConflictException();
    }
    pushes++;
    versions[code] = (versions[code] ?? 0) + 1;
    blobs[code] = (jsonDecode(jsonEncode(blob)) as Map).cast<String, dynamic>();
  }
}

const codice = 'ABCDEFGHJKLM';

int _n = 0;
bool _pronto = false;

/// Un dispositivo: i suoi archivi (in memoria) e la sua app.
class Dispositivo {
  Dispositivo._(this.nome, this.server);

  final String nome;
  final Server server;
  late final Box<Map> profiles, favorites, progress, downloads;
  late final Box prefs;
  late final Box<int> tombstones;
  late final Box<String> credentials;
  late final Box<bool> adult;
  late ProviderContainer app;

  static Future<Dispositivo> nuovo(String nome, Server server) async {
    if (!_pronto) {
      final dir = Directory.systemTemp.createTempSync('broken_iptv_sync_bench');
      Hive.init(dir.path);
      StorageService.catalogs = Directory('${dir.path}/catalogs');
      _pronto = true;
    }
    final d = Dispositivo._(nome, server);
    final i = _n++;
    Future<Box<T>> open<T>(String n) => Hive.openBox<T>('${n}_$i', bytes: Uint8List(0));
    d.profiles = await open<Map>('profiles');
    d.favorites = await open<Map>('favorites');
    d.progress = await open<Map>('progress');
    d.downloads = await open<Map>('downloads');
    d.prefs = await open('prefs');
    d.tombstones = await open<int>('tombstones');
    d.credentials = await open<String>('credentials');
    d.adult = await open<bool>('adult');
    d._start();
    return d;
  }

  void _start() {
    prendi();
    app = ProviderContainer(
      overrides: [
        syncServiceProvider.overrideWithValue(server),
        secureCredentialsServiceProvider.overrideWithValue(
          SecureCredentialsService(null),
        ),
      ],
    );
  }

  /// Da qui in poi "questo dispositivo" è [nome].
  void prendi() {
    StorageService.profilesBox = profiles;
    StorageService.favoritesBox = favorites;
    StorageService.watchProgressBox = progress;
    StorageService.downloadsBox = downloads;
    StorageService.prefsBox = prefs;
    StorageService.tombstonesBox = tombstones;
    StorageService.credentialsBox = credentials;
    StorageService.adultBox = adult;
  }

  /// Chiude e riapre l'app: ciò che fa StorageService.init dopo aver aperto gli
  /// archivi.
  Future<void> riavvia() async {
    app.dispose();
    prendi();
    await PlaylistScope.adoptLegacy();
    _start();
  }

  SyncNotifier get sync {
    prendi();
    return app.read(syncProvider.notifier);
  }

  Future<void> sincronizza() async {
    prendi();
    await app.read(syncProvider.notifier).syncNow();
  }

  Future<void> collega([String code = codice]) async {
    prendi();
    app.read(syncProvider.notifier).setCode(code);
    await app.read(syncProvider.notifier).syncNow();
  }

  List<XtreamProfile> get playlist {
    prendi();
    return app.read(profilesProvider);
  }

  String? password(String id) {
    prendi();
    return SecureCredentialsService(null).localPassword(id);
  }

  Future<void> scrivi(
    String id, {
    String host = 'http://tv.example:8080',
    String user = 'mario',
    String? password = 'segreta',
    String name = 'Casa',
  }) async {
    prendi();
    // Come fa il modulo: stesso server o stesso utente, stesso ambito.
    final row = StorageService.profilesBox.get(id);
    final existing = row == null ? null : XtreamProfile.fromMap(row);
    final same = existing != null && (existing.host == host || existing.username == user);
    await app
        .read(profilesProvider.notifier)
        .upsert(
          XtreamProfile(
            id: id,
            name: name,
            host: host,
            username: user,
            scope: same ? PlaylistScope.of(existing) : null,
          ),
          password: password,
        );
    // Il modulo la mette anche in uso.
    app.read(selectedProfileIdProvider.notifier).select(id);
  }

  Future<void> elimina(String id) async {
    prendi();
    await app.read(profilesProvider.notifier).remove(id);
  }

  void chiudi() => app.dispose();
}

Future<void> attimo([int ms = 3]) => Future<void>.delayed(Duration(milliseconds: ms));
