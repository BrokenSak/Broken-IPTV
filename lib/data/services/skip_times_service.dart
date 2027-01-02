import 'package:dio/dio.dart';

import '../../core/title_match.dart';

/// Un pezzo di video che si può saltare.
typedef SkipSegment = ({Duration start, Duration end});

/// Dove stanno riassunto, sigla e titoli di coda in **questo** video. Ciò che
/// manca non si sa, o non tornava.
class SkipTimes {
  const SkipTimes({
    this.recap,
    this.intro,
    this.credits,
    this.noRecap = false,
    this.noIntro = false,
    this.sameCut = false,
  });

  /// «Nelle puntate precedenti».
  final SkipSegment? recap;

  final SkipSegment? intro;

  /// L'inizio dei titoli di coda.
  final Duration? credits;

  /// L'archivio sa che in questa puntata non c'è: diverso dal non saperne niente.
  final bool noRecap, noIntro;

  /// I tempi sono stati presi su un video che dura quanto questo.
  final bool sameCut;

  /// Questi tempi, con i buchi riempiti da un archivio meno affidabile.
  SkipTimes orElse(SkipTimes other) => SkipTimes(
        recap: recap ?? (noRecap ? null : other.recap),
        intro: intro ?? (noIntro ? null : other.intro),
        credits: credits ?? other.credits,
        noRecap: noRecap || (recap == null && other.noRecap),
        noIntro: noIntro || (intro == null && other.noIntro),
        sameCut: sameCut || other.sameCut,
      );
}

/// Fra la durata del video e quella della versione cronometrata: di più, è un
/// altro montaggio, e la sigla sta da un'altra parte.
const _sameCut = Duration(seconds: 15);

/// Le copie prese dalla TV europea vanno a 25 fotogrammi al secondo invece di
/// 23,976: stesso montaggio, tutto il 4% più corto. Qui si pretende di più,
/// perché il 4% in meno può essere anche un taglio.
const _pal = 25 / 23.976;
const _samePal = Duration(seconds: 5);

/// Tiene solo ciò che ha senso in un video lungo [video].
///
/// ⚠️ I tempi li scrivono gli utenti degli archivi, e ce n'è di sbagliati (code a
/// zero, code dentro la sigla) o presi da un altro montaggio. Nel dubbio niente:
/// un pulsante che manca non si nota, uno che salta una scena sì.
///
/// [recap], [intro] e [credits] sono come li danno gli archivi: un pezzo, o un
/// elenco di pezzi. [scale] li porta su questo video.
SkipTimes _sensible(
  Duration video, {
  Object? recap,
  Object? intro,
  Object? credits,
  double scale = 1,
  bool noRecap = false,
  bool noIntro = false,
  bool sameCut = false,
}) {
  Iterable<Map<Object?, Object?>> entries(Object? kind) =>
      (kind is List ? kind : [kind]).whereType<Map<Object?, Object?>>();

  Iterable<SkipSegment> segments(Object? kind) sync* {
    for (final s in entries(kind)) {
      // Senza inizio comincia col video, senza fine arriva in fondo.
      final start = s['start_ms'] ?? 0, end = s['end_ms'] ?? video.inMilliseconds / scale;
      if (start is! num || end is! num || start < 0 || end <= start) continue;
      yield (
        start: Duration(milliseconds: (start * scale).round()),
        end: Duration(milliseconds: (end * scale).round()),
      );
    }
  }

  SkipSegment? opening(Object? kind, Duration longest) => segments(kind).where((s) {
        final lasts = s.end - s.start;
        return lasts >= const Duration(seconds: 5) && lasts <= longest && s.end <= video ~/ 2;
      }).firstOrNull;

  // Da zero a zero vuol dire «qui non c'è».
  bool none(Object? kind) =>
      entries(kind).any((s) => (s['start_ms'] ?? 0) == 0 && s['end_ms'] == 0);

  return SkipTimes(
    // Un riassunto dura mezzo minuto o due: quelli da cinque, che ci sono, si
    // portano via anche una scena.
    recap: opening(recap, const Duration(minutes: 3)),
    intro: opening(intro, const Duration(minutes: 4)),
    credits: segments(credits)
        .map((s) => s.start)
        .where((c) => c >= video * 0.8 && c <= video - const Duration(seconds: 3))
        .fold<Duration?>(null, (a, b) => a == null || b < a ? b : a),
    noRecap: noRecap || none(recap),
    noIntro: noIntro || none(intro),
    sameCut: sameCut,
  );
}

/// Legge la risposta di TheIntroDB, che dice quanto durava il video cronometrato:
/// se è un altro montaggio, niente.
SkipTimes readTheIntroDb(Object? json, Duration video) {
  const nothing = SkipTimes();
  if (json is! Map || video <= Duration.zero) return nothing;
  final timed = json['group_duration_ms'];
  if (timed is! num || timed <= 0) return nothing;

  bool lasts(double ms, Duration slack) =>
      (ms - video.inMilliseconds).abs() <= slack.inMilliseconds;
  final double scale;
  if (lasts(timed.toDouble(), _sameCut)) {
    scale = 1;
  } else if (lasts(timed / _pal, _samePal)) {
    scale = 1 / _pal;
  } else if (lasts(timed * _pal, _samePal)) {
    scale = _pal;
  } else {
    return nothing;
  }
  return _sensible(
    video,
    recap: json['recap'],
    intro: json['intro'],
    credits: json['credits'],
    scale: scale,
    // Su una copia a 25 fotogrammi i tempi degli altri archivi non valgono.
    sameCut: scale == 1,
  );
}

/// Legge la risposta di SkipDB, che confronta da sé la durata: `out-of-range` è
/// un altro montaggio, `agnostic` vuol dire che non la sa, e allora vale solo se
/// già si sa che il video è quello giusto ([sameCut]).
SkipTimes readSkipDb(Object? json, Duration video, {required bool sameCut}) {
  if (json is! Map || video <= Duration.zero) return const SkipTimes();
  final all = json['segments'];
  if (all is! Map) return const SkipTimes();

  bool checked(Object? s) => s is Map && (s['match'] == 'exact' || s['match'] == 'shifted');
  Object? kind(String name) {
    final s = all[name];
    return checked(s) || (sameCut && s is Map && s['match'] == 'agnostic') ? s : null;
  }

  return _sensible(
    video,
    recap: kind('recap'),
    intro: kind('intro'),
    credits: kind('outro'),
    sameCut: all.values.any((s) => s is Map && s['match'] == 'exact'),
  );
}

/// Legge la risposta di IntroDB, che **non** dice quanto durava il video: vale se
/// il montaggio è già riconosciuto ([sameCut]), o se la sua coda finisce dove
/// finisce questo video.
SkipTimes readIntroDb(Object? json, Duration video, {required bool sameCut}) {
  if (json is! Map || video <= Duration.zero) return const SkipTimes();
  final end = switch (json['outro']) { {'end_ms': final num ms} => ms, _ => null };
  final endsHere = end != null && (end - video.inMilliseconds).abs() <= _samePal.inMilliseconds;
  if (!sameCut && !endsHere) return const SkipTimes();
  return _sensible(
    video,
    recap: json['recap'],
    intro: json['intro'],
    credits: json['outro'],
    noRecap: json['no_recap'] == true,
    noIntro: json['no_intro'] == true,
    sameCut: endsHere,
  );
}

/// Riassunto, sigla e titoli di coda delle puntate, da tre archivi pubblici:
/// TheIntroDB (theintrodb.org), SkipDB (skipdb.tv) e IntroDB (introdb.app).
///
/// ⚠️ Le domande partono da questo dispositivo e **non** passano dal nostro server:
/// le condizioni d'uso del primo vietano gli intermediari (4.3), e di tenersi le
/// risposte. Una domanda per puntata a ciascuno, quando la si guarda, e basta.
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
    final base = _base(endpoint);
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

  /// I tempi di una puntata: prima quelli dell'archivio più affidabile, poi gli
  /// stessi coi buchi riempiti dagli altri, man mano che rispondono.
  ///
  /// Provati su 113 puntate: SkipDB e TheIntroDB vanno d'accordo quasi sempre,
  /// IntroDB sbaglia di oltre dieci secondi una sigla su otto, e va per ultimo.
  Stream<SkipTimes> load({
    required String endpoint,
    required String tmdbId,
    required int season,
    required int episode,
    required Duration video,
  }) async* {
    final where = {'season': season, 'episode': episode};
    final theIntroDb = _get('https://api.theintrodb.org/v4/media', {
      'tmdb_id': tmdbId,
      ...where,
      'duration_ms': video.inMilliseconds,
      // La durata della versione cronometrata: senza, non c'è modo di sapere se i
      // tempi valgono per questo video.
      'details': true,
      'merge_unknown': false,
    });
    // Gli altri due conoscono le serie solo col numero IMDb.
    final imdb = _imdbId(endpoint, tmdbId);
    final skipDb = imdb.then((id) => id == null
        ? null
        : _get('https://api.skipdb.tv/api/segments',
            {'imdb_id': id, ...where, 'duration': video.inSeconds}));
    final introDb = imdb.then((id) => id == null
        ? null
        : _get('https://api.introdb.app/segments', {'imdb_id': id, ...where}));

    var times = readTheIntroDb(await theIntroDb, video);
    yield times;
    times = times.orElse(readSkipDb(await skipDb, video, sameCut: times.sameCut));
    yield times;
    yield times.orElse(readIntroDb(await introDb, video, sameCut: times.sameCut));
  }

  /// Il numero IMDb della serie: lo sa TMDB, e la chiave ce l'ha il nostro server.
  Future<String?> _imdbId(String endpoint, String tmdbId) async {
    final base = _base(endpoint);
    if (base.isEmpty) return null;
    return switch (await _get('$base/v1/series', {'id': tmdbId})) {
      {'imdb': final String id} when RegExp(r'^tt\d+$').hasMatch(id) => id,
      _ => null,
    };
  }

  static String _base(String endpoint) => endpoint.trim().replaceAll(RegExp(r'/+$'), '');

  Future<Object?> _get(String url, Map<String, Object> query) async {
    try {
      return (await _dio.get<Object?>(url, queryParameters: query)).data;
    } catch (_) {
      return null;
    }
  }
}
