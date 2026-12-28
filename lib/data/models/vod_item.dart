import 'json_utils.dart';

class VodItem {
  const VodItem({
    required this.streamId,
    required this.name,
    required this.categoryId,
    this.posterUrl,
    this.containerExtension,
    this.rating,
    this.added = 0,
    this.year,
    this.tmdbId,
  });

  final String streamId;
  final String name;
  final String categoryId;
  final String? posterUrl;
  final String? containerExtension;
  final double? rating;

  /// Unix timestamp when the item was added to the panel (for "Ultimi aggiunti").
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

  factory VodItem.fromJson(Map<String, dynamic> json) => VodItem(
        streamId: json['stream_id'].toString(),
        name: asText(json['name']) ?? 'Film',
        categoryId: (json['category_id'] ?? '').toString(),
        posterUrl: asText(json['stream_icon']),
        containerExtension: asText(json['container_extension']),
        rating: _asDouble(json['rating']),
        added: _asInt(json['added']),
        year: asYear(json['year'] ?? json['releaseDate'] ?? json['release_date']),
        tmdbId: asTmdbId(json['tmdb'] ?? json['tmdb_id']),
      );
}

class VodDetail {
  const VodDetail({
    required this.streamId,
    required this.name,
    this.posterUrl,
    this.plot,
    this.genre,
    this.releaseDate,
    this.cast,
    this.director,
    this.rating,
    this.categoryId,
    required this.containerExtension,
  });

  final String streamId;
  final String name;
  final String? categoryId;
  final String? posterUrl;
  final String? plot;
  final String? genre;
  final String? releaseDate;
  final String? cast;
  final String? director;
  final double? rating;
  final String containerExtension;

  factory VodDetail.fromJson(String streamId, Map<String, dynamic> json) {
    final info = asStringMap(json['info']);
    final movieData = asStringMap(json['movie_data']);
    return VodDetail(
      streamId: streamId,
      name: asText(info['name']) ?? asText(movieData['name']) ?? 'Film',
      posterUrl: asText(info['movie_image']) ?? asText(info['cover_big']),
      plot: asText(info['plot']) ?? asText(info['description']),
      genre: asText(info['genre']),
      releaseDate: asText(info['releasedate']) ?? asText(info['release_date']),
      cast: asText(info['cast']),
      director: asText(info['director']),
      rating: VodItem._asDouble(info['rating']),
      categoryId: asText(movieData['category_id']),
      containerExtension: asText(movieData['container_extension']) ?? 'mp4',
    );
  }
}
