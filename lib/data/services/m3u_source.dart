import 'package:dio/dio.dart';

import '../../core/off_thread.dart';
import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/series_item.dart';
import '../models/vod_item.dart';
import '../models/xtream_category.dart';
import 'catalog_cache.dart';
import 'content_source.dart';
import 'epg_store.dart';
import 'm3u_parser.dart';
import 'panel_http.dart';

/// A [ContentSource] backed by a plain **M3U** playlist plus an optional
/// **XMLTV** EPG (see [parseM3u] for how entries become channels, movies and
/// series). The playlist is cached on disk like the Xtream catalogs; the guide
/// loads on its own, so the channels never wait for it.
class M3uSource implements ContentSource {
  M3uSource({
    required this.m3uUrl,
    Dio? dio,
    this._cache, // exposed to callers as `cache:`
    this._epgStore, // exposed to callers as `epgStore:`
  }) : _dio = dio ??
            createPanelDio(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 60),
            );

  final String m3uUrl;
  final Dio _dio;
  final CatalogCache? _cache;
  final EpgStore? _epgStore;

  Future<M3uPlaylist>? _playlist;

  /// L'indirizzo contiene le credenziali: nella chiave ne va solo l'impronta.
  late final String _cacheKey = m3uCacheKey(m3uUrl);

  /// Fetches and parses the playlist (single-flight; a failure is retried).
  Future<M3uPlaylist> ensureLoaded() => _playlist ??= _load().onError((Object e, st) {
        _playlist = null;
        return Future.error(e, st);
      });

  Future<M3uPlaylist> _load() async {
    final fresh = await _cache?.fresh(_cacheKey);
    if (fresh != null) return _parse(fresh);
    try {
      final resp = await _dio.get<String>(
        m3uUrl,
        options: Options(responseType: ResponseType.plain),
      );
      final text = resp.data ?? '';
      // Una pagina d'errore non deve prendere il posto della lista buona.
      if (!text.contains('#EXTINF')) {
        throw Exception('Il link non contiene una playlist M3U.');
      }
      final playlist = await _parse(text);
      await _cache?.put(_cacheKey, text);
      return playlist;
    } catch (_) {
      final stale = await _cache?.anyAge(_cacheKey);
      if (stale != null) return _parse(stale);
      rethrow;
    }
  }

  static Future<M3uPlaylist> _parse(String text) =>
      offThread(text.length, () => parseM3u(text));

  @override
  Future<void> clearCatalogCache() async => _cache?.clearPrefix(_cacheKey);

  static List<XtreamCategory> _categories(Iterable<String> groups) =>
      [for (final g in groups.toSet()) XtreamCategory(id: g, name: g)];

  // ---- ContentSource ----

  @override
  Future<List<XtreamCategory>> getLiveCategories() async =>
      _categories((await ensureLoaded()).channels.map((c) => c.categoryId));

  @override
  Future<List<Channel>> getLiveStreams({String? categoryId}) async => [
        for (final c in (await ensureLoaded()).channels)
          if (categoryId == null || c.categoryId == categoryId) c,
      ];

  @override
  Future<List<EpgProgram>> getShortEpg(String streamId, {int limit = 20}) async {
    final store = _epgStore;
    if (store == null) return const [];
    final playlist = await ensureLoaded();
    final epgId = playlist.channels
        .where((c) => c.streamId == streamId)
        .firstOrNull
        ?.epgChannelId;
    if (epgId == null || !await store.ensureLoaded()) return const [];
    return store.programsFor(epgId, limit: limit) ?? const [];
  }

  /// Gli indirizzi si chiedono in modo sincrono, a playlist già caricata: chi
  /// costruisce questa sorgente aspetta [ensureLoaded].
  Map<String, String> _urls = const {};

  Future<void> load() async => _urls = (await ensureLoaded()).urls;

  @override
  String liveStreamUrl(String streamId, {String ext = 'ts'}) => _urls[streamId] ?? '';

  @override
  Future<List<XtreamCategory>> getVodCategories() async =>
      _categories((await ensureLoaded()).movies.map((m) => m.categoryId));

  @override
  Future<List<VodItem>> getVodStreams({String? categoryId}) async => [
        for (final m in (await ensureLoaded()).movies)
          if (categoryId == null || m.categoryId == categoryId) m,
      ];

  @override
  Future<VodDetail> getVodInfo(String vodId) async {
    final item =
        (await ensureLoaded()).movies.where((m) => m.streamId == vodId).firstOrNull;
    return VodDetail(
      streamId: vodId,
      name: item?.name ?? 'Film',
      posterUrl: item?.posterUrl,
      containerExtension: item?.containerExtension ?? 'mp4',
    );
  }

  @override
  String vodStreamUrl(String streamId, String containerExtension) => _urls[streamId] ?? '';

  @override
  Future<List<XtreamCategory>> getSeriesCategories() async =>
      _categories((await ensureLoaded()).seriesItems.map((s) => s.categoryId));

  @override
  Future<List<SeriesItem>> getSeries({String? categoryId}) async => [
        for (final s in (await ensureLoaded()).seriesItems)
          if (categoryId == null || s.categoryId == categoryId) s,
      ];

  @override
  Future<SeriesDetail> getSeriesInfo(String seriesId) async {
    final detail = (await ensureLoaded()).series[seriesId];
    if (detail == null) throw Exception('Questa serie non è più nella playlist.');
    return detail;
  }

  @override
  String seriesEpisodeUrl(String episodeId, String containerExtension) =>
      _urls[episodeId] ?? '';

  @override
  Future<DateTime?> getExpiryDate() async => null;

  @override
  Future<AccountInfo?> getAccountInfo() async {
    await ensureLoaded();
    return AccountInfo(
      status: 'Playlist M3U',
      serverUrl: Uri.tryParse(m3uUrl)?.host ?? m3uUrl,
    );
  }
}
