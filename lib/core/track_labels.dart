const _languages = {
  'ita': 'Italiano', 'it': 'Italiano',
  'eng': 'Inglese', 'en': 'Inglese',
  'spa': 'Spagnolo', 'es': 'Spagnolo',
  'fra': 'Francese', 'fre': 'Francese', 'fr': 'Francese',
  'deu': 'Tedesco', 'ger': 'Tedesco', 'de': 'Tedesco',
  'por': 'Portoghese', 'pt': 'Portoghese',
  'rus': 'Russo', 'ru': 'Russo',
  'ara': 'Arabo', 'ar': 'Arabo',
  'jpn': 'Giapponese', 'ja': 'Giapponese',
  'zho': 'Cinese', 'chi': 'Cinese', 'zh': 'Cinese',
};

/// Una traccia audio o di sottotitoli, com'è descritta dentro il video.
typedef TrackInfo = ({String id, String? language, String? title});

/// La lingua in italiano, null se il codice manca o è sconosciuto.
String? languageName(String? code) =>
    _languages[(code ?? '').trim().toLowerCase().split('-').first];

String trackLabel(TrackInfo t) {
  final name = languageName(t.language);
  if (name != null) return name;
  final title = (t.title ?? '').trim();
  if (title.isNotEmpty) return title;
  final lang = (t.language ?? '').trim();
  return lang.isNotEmpty ? lang.toUpperCase() : 'Traccia ${t.id}';
}

/// I "forzati" traducono solo le battute in altra lingua.
bool _isForced(TrackInfo t) =>
    RegExp(r'forced|forzat|signs', caseSensitive: false).hasMatch(t.title ?? '');

/// Etichette dei sottotitoli, distinte anche quando la lingua è la stessa.
List<String> subtitleLabels(List<TrackInfo> tracks) {
  final seen = <String, int>{};
  return [
    for (final t in tracks)
      () {
        final label = '${trackLabel(t)}${_isForced(t) ? ' (forzati)' : ''}';
        final n = seen.update(label, (n) => n + 1, ifAbsent: () => 1);
        return n == 1 ? label : '$label $n';
      }(),
  ];
}

/// Quale sottotitolo accendere da soli: la lingua scelta l'ultima volta, poi
/// l'italiano; quelli completi prima dei forzati. Null se nessuna corrisponde.
String? preferredSubtitle(List<TrackInfo> tracks, String? language) {
  for (final wanted in {?language, 'Italiano'}) {
    final same = tracks.where((t) => trackLabel(t) == wanted);
    final pick = same.where((t) => !_isForced(t)).firstOrNull ?? same.firstOrNull;
    if (pick != null) return pick.id;
  }
  return null;
}
