import 'package:dio/dio.dart';

import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/series_item.dart';
import '../models/vod_item.dart';
import '../models/xtream_category.dart';
import 'catalog_cache.dart';
import 'content_source.dart';
import 'dio_error_utils.dart';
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

  @override
  bool servedOldCopy = false;

  /// Fetches and parses the playlist (single-flight; a failure is retried).
  Future<M3uPlaylist> ensureLoaded() => _playlist ??= _load().onError((Object e, st) {
        _playlist = null;
        return Future.error(e, st);
      });

  Future<M3uPlaylist> _load() async {
    final fresh = await _cache?.read(m3uUrl, parseM3uBytes, maxAge: CatalogCache.ttl);
    if (fresh != null) return fresh;
    try {
      final bytes = await _download();
      final playlist = await parseOffThread(bytes, parseM3uBytes);
      await _cache?.put(m3uUrl, bytes);
      return playlist;
    } catch (_) {
      final old = await _cache?.read(m3uUrl, parseM3uBytes);
      if (old == null) rethrow;
      servedOldCopy = true;
      return old;
    }
  }

  Future<List<int>> _download() async {
    try {
      final response = await _dio.get<List<int>>(
        m3uUrl,
        options: Options(responseType: ResponseType.bytes),
      );
      return response.data ?? const [];
    } on DioException catch (e) {
      throw Exception(messageForDioError(e));
    }
  }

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
      categoryId: item?.categoryId,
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
  Future<AccountInfo?> getAccountInfo() async {
    await ensureLoaded();
    return AccountInfo(
      status: 'Playlist M3U',
      serverUrl: Uri.tryParse(m3uUrl)?.host ?? m3uUrl,
    );
  }
}
