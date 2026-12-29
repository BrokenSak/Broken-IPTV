import 'json_utils.dart';

class SeriesItem {
  const SeriesItem({
    required this.seriesId,
    required this.name,
    required this.categoryId,
    this.coverUrl,
    this.plot,
    this.rating,
    this.added = 0,
    this.year,
    this.tmdbId,
  });

  final String seriesId;
  final String name;
  final String categoryId;
  final String? coverUrl;
  final String? plot;
  final double? rating;

  /// Unix timestamp when the series was added/updated (for "Ultimi aggiunti").
  final int added;

  /// Anno e id TMDB, quando il pannello li manda: servono ad abbinare i
  /// consigli della Home.
  final int? year;
  final String? tmdbId;

  static double? _asDouble(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString());
  }

  static int _asInt(dynamic v) {
    if (v == null) return 0;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString()) ?? 0;
  }

  factory SeriesItem.fromJson(Map<String, dynamic> json) => SeriesItem(
        seriesId: json['series_id'].toString(),
        name: asText(json['name']) ?? 'Serie',
        categoryId: (json['category_id'] ?? '').toString(),
        coverUrl: asText(json['cover']),
        plot: asText(json['plot']),
        rating: _asDouble(json['rating']),
        added: _asInt(json['last_modified'] ?? json['added']),
        year: asYear(json['year'] ?? json['releaseDate'] ?? json['release_date']),
        tmdbId: asTmdbId(json['tmdb'] ?? json['tmdb_id']),
      );
}

class Episode {
  const Episode({
    required this.id,
    required this.title,
    required this.episodeNum,
    required this.season,
    required this.containerExtension,
    this.imageUrl,
  });

  final String id;
  final String title;
  final int episodeNum;
  final int season;
  final String containerExtension;
  final String? imageUrl;

  static int _asInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString()) ?? 0;
  }

  factory Episode.fromJson(Map<String, dynamic> json, int season) {
    final info = asStringMap(json['info']);
    return Episode(
      id: json['id'].toString(),
      title: asText(json['title']) ?? 'Episodio',
      episodeNum: _asInt(json['episode_num']),
      season: season,
      containerExtension: asText(json['container_extension']) ?? 'mp4',
      imageUrl: asText(info['movie_image']) ??
          asText(info['cover_big']) ??
          asText(info['still_path']),
    );
  }
}

class SeriesDetail {
  const SeriesDetail({
    required this.seriesId,
    required this.name,
    this.coverUrl,
    this.plot,
    this.genre,
    this.categoryId,
    this.year,
    this.tmdbId,
    required this.episodesBySeason,
  });

  final String seriesId;
  final String name;
  final String? categoryId;
  final String? coverUrl;
  final String? plot;
  final String? genre;

  /// Come in [SeriesItem]: qui servono a trovare i tempi di sigla e titoli di coda.
  final int? year;
  final String? tmdbId;
  final Map<int, List<Episode>> episodesBySeason;

  /// L'episodio dopo [episodeId], anche nella stagione seguente; null se era
  /// l'ultimo.
  ///
  /// ⚠️ In una lista M3U la stessa puntata può esserci più volte, e le copie
  /// hanno lo stesso id con «.2», «.3» in fondo: non sono la puntata dopo.
  Episode? after(String? episodeId) {
    if (episodeId == null) return null;
    final ordered = [
      for (final season in episodesBySeason.keys.toList()..sort())
        ...episodesBySeason[season]!,
    ];
    bool isCopy(Episode e) => e.id.split('.').first == episodeId.split('.').first;
    var index = ordered.indexWhere((e) => e.id == episodeId);
    // Guardata con la 1.18: la copia ora può stare in una serie a sé.
    if (index < 0) index = ordered.indexWhere(isCopy);
    return index < 0 ? null : ordered.skip(index + 1).where((e) => !isCopy(e)).firstOrNull;
  }

  factory SeriesDetail.fromJson(String seriesId, Map<String, dynamic> json) {
    final info = asStringMap(json['info']);
    // ⚠️ PHP scrive `{"1": [...]}` se le stagioni partono da 1, ma `[[...], [...]]`
    // appena ce n'è una 0 (gli speciali): stesse stagioni, altra forma.
    final raw = json['episodes'];
    final seasons = raw is List
        ? {for (final (i, s) in raw.indexed) '$i': s}
        : asStringMap(raw);

    final episodesBySeason = <int, List<Episode>>{};
    for (final entry in seasons.entries) {
      final season = int.tryParse(entry.key) ?? 0;
      final list = asPanelList(entry.value);
      if (list != null && list.isNotEmpty) {
        episodesBySeason[season] = list
            .whereType<Map>()
            .map((e) => Episode.fromJson(e.cast<String, dynamic>(), season))
            .toList()
          ..sort((a, b) => a.episodeNum.compareTo(b.episodeNum));
      }
    }

    return SeriesDetail(
      seriesId: seriesId,
      name: asText(info['name']) ?? 'Serie',
      coverUrl: asText(info['cover']),
      plot: asText(info['plot']),
      genre: asText(info['genre']),
      categoryId: asText(info['category_id']),
      year: asYear(info['year'] ?? info['releaseDate'] ?? info['release_date']),
      tmdbId: asTmdbId(info['tmdb'] ?? info['tmdb_id']),
      episodesBySeason: episodesBySeason,
    );
  }
}
