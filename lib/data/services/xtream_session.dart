import 'package:dio/dio.dart';

import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/json_utils.dart';
import '../models/series_item.dart';
import '../models/vod_item.dart';
import '../models/xtream_category.dart';
import 'catalog_cache.dart';
import 'content_source.dart';
import 'dio_error_utils.dart';
import 'epg_store.dart';
import 'panel_http.dart';
import 'request_throttle.dart';
import 'xtream_api_service.dart';

/// Gli elementi di un elenco del pannello.
///
/// ⚠️ A response that is not a list means the panel returned an error/HTML page
/// instead of data — usually a temporary block or a connection-limit hit — so
/// surface it rather than show empty.
List<T> _readList<T>(List<int> bytes, T Function(Map<String, dynamic>) fromJson) {
  final data = decodePanelBytes(bytes);
  final list = data is Map && data.isEmpty ? const [] : asPanelList(data);
  if (list == null) throw XtreamSessionException(_whyNoList(data));
  return [
    for (final e in list)
      if (e is Map<String, dynamic>) fromJson(e),
  ];
}

String _whyNoList(dynamic data) {
  final user = data is Map ? asStringMap(data['user_info']) : const {};
  if ('${user['status']}'.toLowerCase() == 'expired') {
    return 'L\'abbonamento risulta scaduto.';
  }
  if ('${user['auth']}' == '0') {
    return 'Il pannello non riconosce utente o password: controllali in Modifica playlist.';
  }
  return 'Il server non ha restituito dati validi. '
      'Potrebbe aver raggiunto il limite di connessioni o bloccato '
      'temporaneamente l\'accesso. Riprova tra qualche minuto.';
}

/// Una pagina di blocco al posto della guida lancia; una guida vuota no, è la
/// risposta giusta per i canali che non ce l'hanno.
List<EpgProgram> _readShortEpg(List<int> bytes) {
  final data = decodePanelBytes(bytes);
  if (data is! Map && data is! List) {
    throw XtreamSessionException('Guida non disponibile.');
  }
  return [
    for (final e in (data is Map ? asPanelList(data['epg_listings']) : null) ?? const [])
      if (e is Map<String, dynamic>) EpgProgram.fromJson(e),
  ];
}

/// An authenticated Xtream Codes session for a specific profile. Unlike
/// [XtreamApiService] (used only for the stateless "test connection" check),
/// this holds the credentials and is used for every actual data call once a
/// profile has been selected.
class XtreamSession implements ContentSource {
  XtreamSession({
    required String host,
    required this.username,
    required this.password,
    Dio? dio,
    this._cache, // exposed to callers as `cache:`
    this._epgStore, // exposed to callers as `epgStore:`
  })  : host = XtreamApiService.normalizeHost(host),
        _dio = dio ?? createPanelDio();

  final String host;
  final String username;
  final String password;
  final Dio _dio;
  final CatalogCache? _cache;

  /// Bulk EPG (panel xmltv.php): one download for the whole guide, so channel
  /// tiles don't turn into hundreds of per-channel calls. Null → per-channel.
  final EpgStore? _epgStore;

  /// streamId → epg_channel_id, built once from the (disk-cached) full
  /// channel list; memoized as a future so concurrent tiles share the work.
  Future<Map<String, String>>? _epgIdMap;

  /// In-flight de-duplication for cacheable calls: concurrent identical
  /// requests (e.g. counts + search both wanting the full channel list before
  /// the cache is written) share one network hit.
  final _inflight = <String, Future<dynamic>>{};

  @override
  bool servedOldCopy = false;

  /// Short disk cache for the per-channel EPG too: re-entering a screen (or
  /// relaunching the app) must not re-fire hundreds of `get_short_epg` calls.
  static const _epgTtl = Duration(minutes: 15);

  /// Per quanto un elenco arrivato vuoto si considera un guasto del pannello.
  static const _emptyIsFault = Duration(days: 7);

  /// One global pacer for the EPG calls (see [RequestThrottle]): grids fire
  /// them in bursts while scrolling, and panel flood protection blocks
  /// accounts for exactly that pattern. Account info stays always-fresh.
  static final _epgThrottle = RequestThrottle();

  String _key(String action, Map<String, String> extra) =>
      '$host|$username|$action|${extra.entries.map((e) => '${e.key}=${e.value}').join('&')}';

  /// Single-flight per key: identical concurrent calls share one request.
  // NB: the cleanup callback must have a BLOCK body — `=> map.remove(k)`
  // returns the removed future and whenComplete would then wait for it,
  // i.e. the future would wait for itself (deadlock: every call hung).
  Future<T> _once<T>(String key, Future<T> Function() run) =>
      (_inflight[key] ??= run().whenComplete(() {
        _inflight.remove(key);
      })) as Future<T>;

  /// The raw answer to [action], as bytes: many Xtream panels return JSON with a
  /// non-JSON Content-Type (e.g. text/html), so decoding it is on us.
  Future<List<int>> _download(String action, [Map<String, String> extra = const {}]) async {
    Future<List<int>> get() async {
      final response = await _dio.get<List<int>>(
        '$host/player_api.php',
        queryParameters: {
          'username': username,
          'password': password,
          if (action.isNotEmpty) 'action': action,
          ...extra,
        },
        options: Options(responseType: ResponseType.bytes),
      );
      return response.data ?? const [];
    }

    try {
      // EPG bursts get paced; everything else goes straight out.
      return await (action == 'get_short_epg' ? _epgThrottle.run(get) : get());
    } on DioException catch (e) {
      throw XtreamSessionException(messageForDioError(e));
    }
  }

  /// Un oggetto del pannello (il conto, la scheda di un film o di una serie).
  Future<Map<String, dynamic>?> _object(String action,
      [Map<String, String> extra = const {}]) async {
    final data = await parseOffThread(await _download(action, extra), decodePanelBytes);
    return data is Map<String, dynamic> ? data : null;
  }

  /// Un catalogo intero, o una sua categoria: dal disco finché è fresco (slow
  /// panels take tens of seconds per catalog call; see [CatalogCache]).
  Future<List<T>> _list<T>(String action, T Function(Map<String, dynamic>) fromJson,
      [String? categoryId]) {
    final extra = {'category_id': ?categoryId};
    final key = _key(action, extra);
    return _once(key, () => _fetchList(action, extra, key, _reader(fromJson)));
  }

  /// Statico: così non cattura la sessione, che in un isolate non può entrare.
  static List<T> Function(List<int>) _reader<T>(T Function(Map<String, dynamic>) fromJson) =>
      (bytes) => _readList(bytes, fromJson);

  Future<List<T>> _fetchList<T>(String action, Map<String, String> extra, String key,
      List<T> Function(List<int>) parse) async {
    final fresh = await _cache?.read(key, parse, maxAge: CatalogCache.ttl);
    if (fresh != null) return fresh;

    XtreamSessionException? failure;
    var list = <T>[];
    try {
      final bytes = await _download(action, extra);
      list = await parseOffThread(bytes, parse);
      if (list.isNotEmpty) {
        await _cache?.put(key, bytes);
        return list;
      }
    } on XtreamSessionException catch (e) {
      failure = e;
    }
    // Rete giù, pagina di blocco, o un elenco che il pannello manda vuoto per
    // qualche minuto: meglio la copia di prima. Vuoto da una settimana, invece,
    // è vuoto davvero.
    final old =
        await _cache?.read(key, parse, maxAge: failure == null ? _emptyIsFault : null);
    if (old != null) {
      servedOldCopy = true;
      return old;
    }
    if (failure != null) throw failure;
    return list;
  }

  static int? _asIntStatic(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString());
  }

  /// Full account/subscription info for the Account panel (expiry, connection
  /// limits, trial flag, server) from user_info + server_info.
  @override
  Future<AccountInfo?> getAccountInfo() async {
    final data = await _object('');
    final u = asStringMapOrNull(data?['user_info']);
    final s = asStringMapOrNull(data?['server_info']);
    if (u == null) return null;

    DateTime? toDate(dynamic v) {
      final n = _asIntStatic(v);
      if (n == null || n == 0) return null;
      return DateTime.fromMillisecondsSinceEpoch(n * 1000);
    }

    bool? toBool(dynamic v) {
      if (v == null) return null;
      final n = _asIntStatic(v);
      if (n != null) return n == 1;
      final str = v.toString().toLowerCase();
      if (str == 'true') return true;
      if (str == 'false') return false;
      return null;
    }

    return AccountInfo(
      status: u['status']?.toString(),
      expiresAt: toDate(u['exp_date']),
      isTrial: toBool(u['is_trial']),
      activeConnections: _asIntStatic(u['active_cons']),
      maxConnections: _asIntStatic(u['max_connections']),
      createdAt: toDate(u['created_at']),
      serverUrl: s?['url']?.toString() ?? host,
      timezone: s?['timezone']?.toString(),
    );
  }

  @override
  Future<List<XtreamCategory>> getLiveCategories() =>
      _list('get_live_categories', XtreamCategory.fromJson);

  @override
  Future<List<Channel>> getLiveStreams({String? categoryId}) =>
      _list('get_live_streams', Channel.fromJson, categoryId);

  @override
  Future<List<EpgProgram>> getShortEpg(String streamId, {int limit = 20}) async {
    // Preferred path: the bulk guide (xmltv.php), downloaded once for ALL
    // channels — the way mainstream IPTV apps do it. Falls back to the
    // per-channel call (throttled + cached) when the panel has no usable
    // XMLTV or this channel isn't in it.
    final store = _epgStore;
    if (store != null && await store.ensureLoaded()) {
      final ids = await _epgIds();
      final epgId = ids[streamId];
      if (epgId != null) {
        final programs = store.programsFor(epgId, limit: limit);
        if (programs != null) return programs;
      } else if (ids.isNotEmpty) {
        // È il pannello a dire che questo canale non ha guida: chiederla
        // sarebbe una chiamata a vuoto per ogni riquadro.
        return const [];
      }
    }

    final extra = {'stream_id': streamId, 'limit': '$limit'};
    final key = _key('get_short_epg', extra);
    return _once(key, () async {
      final fresh = await _cache?.read(key, _readShortEpg, maxAge: _epgTtl);
      if (fresh != null) return fresh;
      final bytes = await _download('get_short_epg', extra);
      final programs = _readShortEpg(bytes);
      await _cache?.put(key, bytes);
      return programs;
    });
  }

  /// Maps a live stream id to its `epg_channel_id` using the (disk-cached)
  /// full channel list; memoized so concurrent tiles share one lookup.
  Future<Map<String, String>> _epgIds() => _epgIdMap ??= () async {
        try {
          return {
            for (final c in await getLiveStreams()) c.streamId: ?c.epgChannelId,
          };
        } catch (_) {
          _epgIdMap = null; // Un errore passeggero non vale tutta la sessione.
          return const <String, String>{};
        }
      }();

  @override
  Future<List<XtreamCategory>> getVodCategories() =>
      _list('get_vod_categories', XtreamCategory.fromJson);

  @override
  Future<List<VodItem>> getVodStreams({String? categoryId}) =>
      _list('get_vod_streams', VodItem.fromJson, categoryId);

  @override
  Future<VodDetail> getVodInfo(String vodId) async {
    final data = await _object('get_vod_info', {'vod_id': vodId});
    if (data == null) throw XtreamSessionException('Dettagli film non disponibili.');
    return VodDetail.fromJson(vodId, data);
  }

  @override
  Future<List<XtreamCategory>> getSeriesCategories() =>
      _list('get_series_categories', XtreamCategory.fromJson);

  @override
  Future<List<SeriesItem>> getSeries({String? categoryId}) =>
      _list('get_series', SeriesItem.fromJson, categoryId);

  @override
  Future<SeriesDetail> getSeriesInfo(String seriesId) async {
    final data = await _object('get_series_info', {'series_id': seriesId});
    if (data == null) throw XtreamSessionException('Dettagli serie non disponibili.');
    return SeriesDetail.fromJson(seriesId, data);
  }

  /// Con `Uri` e non a mano: un `#`, un `?` o una `/` nella password
  /// spezzerebbero l'indirizzo.
  String _streamUrl(String kind, String file) =>
      '$host/${Uri(pathSegments: [kind, username, password, file]).path}';

  @override
  String vodStreamUrl(String streamId, String containerExtension) =>
      _streamUrl('movie', '$streamId.$containerExtension');

  @override
  String seriesEpisodeUrl(String episodeId, String containerExtension) =>
      _streamUrl('series', '$episodeId.$containerExtension');

  // Raw MPEG-TS is a continuous live stream (the .m3u8 variant is often a
  // short VOD-like window that stops after ~30s), so default live playback
  // to .ts to keep it running indefinitely.
  @override
  String liveStreamUrl(String streamId, {String ext = 'ts'}) =>
      _streamUrl('live', '$streamId.$ext');
}

class XtreamSessionException implements Exception {
  XtreamSessionException(this.message);
  final String message;

  @override
  String toString() => message;
}
