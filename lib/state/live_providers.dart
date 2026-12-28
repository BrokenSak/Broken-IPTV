import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/no_retry.dart';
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

  // Disk cache for the catalogs: instant loads on slow panels and an offline
  // fallback (see CatalogCache).
  final cache = CatalogCache.of(profileId);
  if (profile.isM3u) {
    final epgUrl = profile.epgUrl?.trim() ?? '';
    final source = M3uSource(
      m3uUrl: withScheme(profile.m3uUrl ?? profile.host),
      cache: cache,
      epgStore: epgUrl.isEmpty ? null : _guide(cache, withScheme(epgUrl)),
    );
    await source.load();
    return source;
  }

  final password = await ref.watch(profileRepositoryProvider).getPassword(profileId);
  if (password == null) return null;

  final username = profile.username;
  return XtreamSession(
    host: profile.host,
    username: username,
    password: password,
    cache: cache,
    epgStore: _guide(
      cache,
      '${XtreamApiService.normalizeHost(profile.host)}/xmltv.php',
      {'username': username, 'password': password},
    ),
  );
}, retry: mai);

/// Bulk EPG: the whole guide in ONE request, kept on a file per playlist —
/// instead of one get_short_epg per visible channel tile.
EpgStore _guide(CatalogCache cache, String url, [Map<String, String>? query]) => EpgStore(
      fetch: () => _downloadGuide(url, query: query),
      cacheFile: cache.guide(url),
    );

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
  final programs = await repo.getShortEpg(streamId);
  if (programs.isNotEmpty && ref.mounted) {
    // Su una TV accesa per giorni i programmi in memoria finiscono.
    final renew = Timer(const Duration(hours: 1), ref.invalidateSelf);
    ref.onDispose(renew.cancel);
  }
  return programs;
}, retry: mai);

/// Scatta ogni minuto: chi lo guarda tiene il programma in onda (e la sua
/// barra) al passo con l'orologio.
final minuteProvider = StreamProvider.autoDispose<int>(
    (ref) => Stream.periodic(const Duration(minutes: 1), (n) => n));

/// All live channels across categories, for in-catalog search.
final allChannelsProvider = FutureProvider<List<Channel>>((ref) async {
  final repo = await ref.watch(liveRepositoryProvider.future);
  if (repo == null) throw const NoActivePlaylistException();
  return repo.getAllChannels();
}, retry: mai);

/// Subscription expiry date for the active profile (null if unknown/unlimited).
final expiryDateProvider = FutureProvider<DateTime?>(
    (ref) async => (await ref.watch(accountInfoProvider.future))?.expiresAt,
    retry: mai);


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
