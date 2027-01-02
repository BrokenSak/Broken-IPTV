import 'package:dio/dio.dart';

import '../../core/title_match.dart';

/// Un pezzo di video che si può saltare.
typedef SkipSegment = ({Duration start, Duration end});

/// Dove stanno riassunto, sigla e titoli di coda in **questo** video. Ciò che
/// manca non si sa, o non tornava.
class SkipTimes {
  const SkipTimes({this.recap, this.intro, this.credits});

  /// «Nelle puntate precedenti».
  final SkipSegment? recap;

  final SkipSegment? intro;

  /// L'inizio dei titoli di coda.
  final Duration? credits;
}

/// Fra la durata del video e quella della versione cronometrata: di più, è un
/// altro montaggio, e la sigla sta da un'altra parte.
const _sameCut = Duration(seconds: 15);

/// Le copie prese dalla TV europea vanno a 25 fotogrammi al secondo invece di
/// 23,976: stesso montaggio, tutto il 4% più corto. Qui si pretende di più,
/// perché il 4% in meno può essere anche un taglio.
const _pal = 25 / 23.976;
const _samePal = Duration(seconds: 5);

/// Legge la risposta di TheIntroDB e la riporta su un video lungo [video].
///
/// ⚠️ I tempi li scrivono gli utenti dell'archivio, e ce n'è di sbagliati (code
/// a zero, code dentro la sigla) o presi da un altro montaggio. Nel dubbio
/// niente: un pulsante che manca non si nota, uno che salta una scena sì.
SkipTimes? readSkipTimes(Object? json, Duration video) {
  if (json is! Map || video <= Duration.zero) return null;
  final timed = json['group_duration_ms'];
  if (timed is! num || timed <= 0) return null;

  final length = video.inMilliseconds;
  bool lasts(double ms, Duration slack) => (ms - length).abs() <= slack.inMilliseconds;
  final double scale;
  if (lasts(timed.toDouble(), _sameCut)) {
    scale = 1;
  } else if (lasts(timed / _pal, _samePal)) {
    scale = 1 / _pal;
  } else if (lasts(timed * _pal, _samePal)) {
    scale = _pal;
  } else {
    return null;
  }

  Iterable<SkipSegment> segments(String kind) sync* {
    final list = json[kind];
    if (list is! List) return;
    for (final s in list) {
      if (s is! Map) continue;
      // Senza inizio comincia col video, senza fine arriva in fondo.
      final start = s['start_ms'] ?? 0, end = s['end_ms'] ?? timed;
      if (start is! num || end is! num || start < 0 || end <= start) continue;
      yield (
        start: Duration(milliseconds: (start * scale).round()),
        end: Duration(milliseconds: (end * scale).round()),
      );
    }
  }

  SkipSegment? opening(String kind, Duration longest) => segments(kind).where((s) {
        final lasts = s.end - s.start;
        return lasts >= const Duration(seconds: 5) && lasts <= longest && s.end <= video ~/ 2;
      }).firstOrNull;

  // Un riassunto da zero a zero vuol dire «qui non c'è». Dura mezzo minuto o due:
  // quelli da cinque, che ci sono, si portano via anche una scena.
  final recap = opening('recap', const Duration(minutes: 3));
  final intro = opening('intro', const Duration(minutes: 4));
  final credits = segments('credits')
      .map((s) => s.start)
      .where((c) => c >= video * 0.8 && c <= video - const Duration(seconds: 3))
      .fold<Duration?>(null, (a, b) => a == null || b < a ? b : a);
  return recap == null && intro == null && credits == null
      ? null
      : SkipTimes(recap: recap, intro: intro, credits: credits);
}

/// Riassunto, sigla e titoli di coda delle puntate, da TheIntroDB (theintrodb.org).
///
/// ⚠️ La domanda parte da questo dispositivo e **non** passa dal nostro server:
/// le condizioni d'uso dell'archivio vietano gli intermediari (4.3), e di tenersi
/// le risposte. Una domanda per puntata, quando la si guarda, e basta.
class SkipTimesService {
  SkipTimesService({Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 15),
            ));

  final Dio _dio;

  /// L'id TMDB della serie che nella playlist si chiama [name], quando il
  /// pannello non lo manda. Lo cerca il nostro server ([endpoint]), che ha la
  /// chiave. Null se non c'è, se non è chiaro quale sia, o se non risponde.
  Future<String?> findSeries(String endpoint, String name, int? year) async {
    final base = endpoint.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty) return null;
    for (final query in searchTitles(name)) {
      final json = await _get('$base/v1/series', {'q': query});
      if (json case {'items': final List items}) {
        final id = pickSeries(name, year, [
          for (final i in items)
            if (i case {'id': final int id, 't': final String title})
              (
                title: (
                  tmdbId: '$id',
                  title: title,
                  original: i['o'] as String?,
                  year: i['y'] as int?,
                ),
                votes: (i['n'] as num? ?? 0).toInt(),
              ),
        ]);
        if (id != null) return id;
      } else {
        return null;
      }
    }
    return null;
  }

  Future<SkipTimes?> load({
    required String tmdbId,
    required int season,
    required int episode,
    required Duration video,
  }) async =>
      readSkipTimes(
        await _get('https://api.theintrodb.org/v4/media', {
          'tmdb_id': tmdbId,
          'season': season,
          'episode': episode,
          'duration_ms': video.inMilliseconds,
          // La durata della versione cronometrata: senza, non c'è modo di sapere
          // se i tempi valgono per questo video.
          'details': true,
          'merge_unknown': false,
        }),
        video,
      );

  Future<Object?> _get(String url, Map<String, Object> query) async {
    try {
      return (await _dio.get<Object?>(url, queryParameters: query)).data;
    } catch (_) {
      return null;
    }
  }
}
