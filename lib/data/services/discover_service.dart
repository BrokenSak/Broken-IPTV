import 'dart:convert';

import 'package:dio/dio.dart';

import 'storage_service.dart';

/// Un titolo consigliato, com'è su TMDB: non è detto che sia nella playlist.
class DiscoverItem {
  const DiscoverItem({
    required this.isSeries,
    required this.tmdbId,
    required this.title,
    this.original,
    this.year,
    this.posterPath,
  });

  final bool isSeries;
  final String tmdbId;
  final String title;
  final String? original;
  final int? year;
  final String? posterPath;

  String? get posterUrl =>
      posterPath == null ? null : 'https://image.tmdb.org/t/p/w342$posterPath';
}

class DiscoverSection {
  const DiscoverSection({required this.title, required this.items});

  final String title;
  final List<DiscoverItem> items;
}

/// Legge le sezioni; quelle malformate si saltano, mai un'eccezione.
List<DiscoverSection> parseDiscover(String body) {
  final Object? json;
  try {
    json = jsonDecode(body);
  } catch (_) {
    return const [];
  }
  if (json case {'sections': final List sections}) {
    return [
      for (final s in sections)
        if (s case {'title': final String title, 'items': final List items})
          DiscoverSection(title: title, items: [
            for (final i in items)
              if (i case {'k': final String kind, 'id': final int id, 't': final String name})
                DiscoverItem(
                  isSeries: kind == 'tv',
                  tmdbId: '$id',
                  title: name,
                  original: i['o'] as String?,
                  year: i['y'] as int?,
                  posterPath: i['p'] as String?,
                ),
          ]),
    ];
  }
  return const [];
}

/// Il server ha già tutte le sezioni? Appena acceso le prepara una alla volta.
bool _isComplete(String body) => !body.contains('"complete":false');

/// I consigli della Home, dal nostro server (vedi `sync_worker/`), che li prende
/// da TMDB. È un elenco uguale per tutti: di questo dispositivo non parte niente.
class DiscoverService {
  DiscoverService({Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 20),
            ));

  final Dio _dio;

  static const _bodyKey = 'discover_body';
  static const _atKey = 'discover_at';
  static const _ttl = Duration(hours: 12);

  /// Dalla rete al massimo ogni 12 ore. Senza rete vale l'ultimo elenco, e senza
  /// nemmeno quello la Home usa solo la playlist: non lancia mai.
  Future<List<DiscoverSection>> load(String endpoint) async {
    final prefs = StorageService.prefsBox;
    final saved = prefs.get(_bodyKey) as String?;
    final at = DateTime.fromMillisecondsSinceEpoch(prefs.get(_atKey) as int? ?? 0);
    if (saved != null && DateTime.now().difference(at).abs() < _ttl) {
      return parseDiscover(saved);
    }
    try {
      final base = endpoint.trim().replaceAll(RegExp(r'/+$'), '');
      final resp = await _dio.get<String>(
        '$base/v1/discover',
        options: Options(responseType: ResponseType.plain),
      );
      final sections = parseDiscover(resp.data ?? '');
      if (sections.isNotEmpty) {
        prefs.put(_bodyKey, resp.data);
        // Un elenco a metà si mostra, ma al prossimo avvio si richiede.
        prefs.put(
            _atKey, _isComplete(resp.data!) ? DateTime.now().millisecondsSinceEpoch : 0);
        return sections;
      }
    } catch (_) {}
    return saved == null ? const [] : parseDiscover(saved);
  }
}
