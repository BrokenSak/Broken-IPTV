import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../core/adult_filter.dart';
import '../core/no_retry.dart';
import '../core/stable_hash.dart';
import '../data/models/channel.dart';
import '../data/models/epg_program.dart';
import '../data/models/xtream_category.dart';
import '../data/models/xtream_profile.dart';
import '../data/repositories/live_repository.dart';
import '../data/services/catalog_cache.dart';
import '../data/services/content_source.dart';
import '../data/services/epg_store.dart';
import '../data/services/m3u_source.dart';
import '../data/services/panel_http.dart';
import '../data/services/storage_service.dart';
import '../data/services/xtream_api_service.dart';
import '../data/services/xtream_session.dart';
import 'profile_providers.dart';

/// Thrown by catalog providers when there is no active playlist/session, so
/// the UI can show a clear message instead of an ambiguous "empty" state.
class NoActivePlaylistException implements Exception {
  const NoActivePlaylistException();
  @override
  String toString() => 'Nessuna playlist attiva. Selezionane una dalle Impostazioni.';
}

/// Builds the content source (Xtream session or M3U playlist) for whichever
/// profile is currently selected. Resolves to null if nothing is selected yet.
/// Kept named `xtreamSessionProvider` for continuity across the app.
final xtreamSessionProvider = FutureProvider<ContentSource?>((ref) async {
  final profileId = ref.watch(selectedProfileIdProvider);
  if (profileId == null) return null;

  XtreamProfile? mine(List<XtreamProfile> all) =>
      all.where((p) => p.id == profileId).firstOrNull;
  // Solo la playlist in uso: un'altra aggiunta o cambiata altrove non deve far
  // ripartire cataloghi e guide. `updatedAt` c'è per la password.
  ref.watch(profilesProvider.select((all) {
    final p = mine(all);
    return p == null
        ? null
        : (p.kind, p.host, p.username, p.m3uUrl, p.epgUrl, p.updatedAt);
  }));
  final profile = mine(ref.read(profilesProvider));
  if (profile == null) return null;

  if (profile.isM3u) {
    final epgUrl = profile.epgUrl?.trim() ?? '';
    final source = M3uSource(
      m3uUrl: profile.m3uUrl ?? profile.host,
      cache: CatalogCache(StorageService.catalogCacheBox),
      epgStore: epgUrl.isEmpty
          ? null
          : EpgStore(
              fetch: () => _downloadGuide(epgUrl),
              cacheFile: await _guideFile('m3u_${stableHash(epgUrl)}'),
            ),
    );
    await source.load();
    return source;
  }

  final password = await ref.watch(profileRepositoryProvider).getPassword(profileId);
  if (password == null) return null;

  final host = XtreamApiService.normalizeHost(profile.host);
  final username = profile.username;

  // Bulk EPG (xmltv.php): the whole guide in ONE request, cached on a file
  // per profile — instead of one get_short_epg per visible channel tile.
  final epgStore = EpgStore(
    fetch: () => _downloadGuide('$host/xmltv.php',
        query: {'username': username, 'password': password}),
    cacheFile: await _guideFile('$host|$username'),
  );

  return XtreamSession(
    host: profile.host,
    username: username,
    password: password,
    // Disk cache for the catalog calls: instant loads on slow panels and an
    // offline fallback (see CatalogCache).
    cache: CatalogCache(StorageService.catalogCacheBox),
    epgStore: epgStore,
  );
}, retry: mai);

/// Dove tenere la guida di una playlist; null se non c'è una cartella (test).
Future<File?> _guideFile(String owner) async {
  try {
    final dir = await getApplicationSupportDirectory();
    final safe = owner.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return File('${dir.path}${Platform.pathSeparator}epg_$safe.xml');
  } catch (_) {
    return null;
  }
}

Future<List<int>?> _downloadGuide(String url, {Map<String, String>? query}) async {
  final dio = createPanelDio(receiveTimeout: const Duration(minutes: 3));
  final resp = await dio.get<List<int>>(
    url,
    queryParameters: query,
    options: Options(responseType: ResponseType.bytes),
  );
  return resp.data;
}

/// Full account/subscription info for the Account panel (null if unavailable).
final accountInfoProvider = FutureProvider<AccountInfo?>((ref) async {
  final source = await ref.watch(xtreamSessionProvider.future);
  if (source == null) return null;
  try {
    return await source.getAccountInfo();
  } catch (_) {
    return null;
  }
}, retry: mai);

final liveRepositoryProvider = FutureProvider<LiveRepository?>((ref) async {
  final session = await ref.watch(xtreamSessionProvider.future);
  if (session == null) return null;
  return LiveRepository(session);
}, retry: mai);

final liveCategoriesProvider = FutureProvider<List<XtreamCategory>>((ref) async {
  final repo = await ref.watch(liveRepositoryProvider.future);
  if (repo == null) throw const NoActivePlaylistException();
  return repo.getCategories();
}, retry: mai);

final shortEpgProvider = FutureProvider.family<List<EpgProgram>, String>((ref, streamId) async {
  final repo = await ref.watch(liveRepositoryProvider.future);
  if (repo == null) return const [];
  return repo.getShortEpg(streamId);
}, retry: mai);

/// All live channels across categories, for in-catalog search.
final allChannelsProvider = FutureProvider<List<Channel>>((ref) async {
  final repo = await ref.watch(liveRepositoryProvider.future);
  if (repo == null) throw const NoActivePlaylistException();
  return repo.getAllChannels();
}, retry: mai);

/// Subscription expiry date for the active profile (null if unknown/unlimited).
final expiryDateProvider = FutureProvider<DateTime?>((ref) async {
  final session = await ref.watch(xtreamSessionProvider.future);
  if (session == null) return null;
  try {
    return await session.getExpiryDate();
  } catch (_) {
    return null;
  }
}, retry: mai);

/// Set of adult live channel ids, so live Preferiti can drop porn channels.
final adultLiveIdsProvider = FutureProvider<Set<String>>((ref) async {
  final cats = await ref.watch(liveCategoriesProvider.future);
  final adultCats = {for (final c in cats) if (isAdultCategory(c.name)) c.id};
  if (adultCats.isEmpty) return const {};
  final all = await ref.watch(allChannelsProvider.future);
  return {for (final c in all) if (adultCats.contains(c.categoryId)) c.streamId};
}, retry: mai);

/// Per-category channel counts (categoryId -> count) for the live sidebar.
/// Derived from [allChannelsProvider] so the full-catalog download happens
/// once — this used to call getAllChannels() itself, firing a second parallel
/// full download every time the TV screen opened.
final liveCategoryCountsProvider = FutureProvider<Map<String, int>>((ref) async {
  final List<Channel> all;
  try {
    all = await ref.watch(allChannelsProvider.future);
  } on NoActivePlaylistException {
    return const {};
  }
  final counts = <String, int>{};
  for (final c in all) {
    counts[c.categoryId] = (counts[c.categoryId] ?? 0) + 1;
  }
  return counts;
}, retry: mai);
