/// Riconoscere lo stesso titolo scritto in due modi.
///
/// Nelle playlist i nomi hanno attorno di tutto — "IT - Dune: Parte Due (2024)
/// 4K HEVC" — e bisogna ricondurli a "Dune - Parte due" del 2024. Nel dubbio si
/// rinuncia: un consiglio in meno non si nota, uno che apre il film sbagliato sì.
library;

/// Un titolo della playlist.
typedef LibraryTitle = ({String id, String name, int? year, String? tmdbId});

/// Un titolo consigliato, con le sue varianti di nome.
typedef WantedTitle = ({String tmdbId, String title, String? original, int? year});

typedef _Key = ({String text, int? year});

final _brackets = RegExp(r'[\[({|][^\])}|]*[\])}|]');
final _bracketYear = RegExp(r'[\[(]\s*((?:19|20)\d{2})\s*[\])]');
final _trailingYear = RegExp(r'^(.*\S)[\s\-–_.]+((?:19|20)\d{2})$');
final _prefix = RegExp(r'^\s*(?:[A-Z0-9+]{2,5}(?:[\-/ ][A-Z0-9+]{2,5})?)\s*[\-–|:]\s+(?=\S)');
final _quality = RegExp(
  r'\b(?:4k|8k|uhd|fhd|full ?hd|hdr10\+?|hdr|dv|hevc|h\.?26[45]|x26[45]|2160p|1080p|720p|480p|'
  r'web-?dl|web-?rip|blu-?ray|bd-?rip|dvd-?rip|hd-?cam|multi|dual audio)\b',
  caseSensitive: false,
);
final _upperTag = RegExp(r'\s(?:HD|SD|ITA|ENG|SUB|VOSE?|LAT|MULTI|CAM|TS)(?=\s|$)');
final _notWord = RegExp(r'[^a-z0-9]+');

const _accents = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ç': 'c',
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
  'ñ': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ý': 'y', 'æ': 'ae', 'œ': 'oe', 'ß': 'ss',
};

/// Solo lettere e numeri, minuscoli e senza accenti.
String foldTitle(String s) {
  final out = StringBuffer();
  for (final rune in s.toLowerCase().runes) {
    final c = String.fromCharCode(rune);
    out.write(_accents[c] ?? c);
  }
  // L'apostrofo unisce ("L'uomo"), tutto il resto separa.
  return out
      .toString()
      .replaceAll(RegExp("['’`]"), '')
      .replaceAll(_notWord, ' ')
      .trim();
}

/// Tutti i modi ragionevoli di leggere un nome di playlist.
///
/// Più d'uno, perché le stesse parole possono essere etichetta o titolo: in
/// "IT - Capitolo due" *IT* è il film, in "IT - Dune" è la lingua; in "Wonder
/// Woman 1984" il numero non è l'anno.
Set<_Key> _keysOf(String name, int? knownYear) {
  final bracketYear = int.tryParse(_bracketYear.firstMatch(name)?[1] ?? '');
  final year = knownYear ?? bracketYear;
  final keys = <_Key>{};
  void add(String text, int? y) {
    final folded = foldTitle(text);
    if (folded.isNotEmpty) keys.add((text: folded, year: y));
  }

  final bare = name.replaceAll(_brackets, ' ');
  for (final start in {bare, bare.replaceFirst(_prefix, '')}) {
    var text = start.replaceAll(_quality, ' ');
    // I tag in maiuscolo valgono solo in coda a un titolo che non è tutto
    // maiuscolo: in "THE CAM GIRL" quelle sono parole.
    if (text != text.toUpperCase()) text = text.replaceAll(_upperTag, ' ');
    text = text.trim().replaceFirst(RegExp(r'[\s\-–_.|:]+$'), '');
    add(text, year);
    if (year == null) {
      final m = _trailingYear.firstMatch(text);
      if (m != null) add(m[1]!, int.parse(m[2]!));
    }
  }
  return keys;
}

/// Per ogni titolo cercato, l'id corrispondente nella playlist (o null).
List<String?> matchTitles(List<LibraryTitle> library, List<WantedTitle> wanted) {
  final byTmdb = <String, String>{};
  // Prima si guarda cosa serve, poi si scorre la playlist una volta: può avere
  // decine di migliaia di voci, i consigli sono poche centinaia.
  final needed = <String>{
    for (final w in wanted) ...[
      foldTitle(w.title),
      if (w.original != null) foldTitle(w.original!),
    ],
  }..remove('');
  final byText = <String, List<({LibraryTitle item, int? year})>>{};
  for (final item in library) {
    final tmdb = item.tmdbId;
    if (tmdb != null) byTmdb.putIfAbsent(tmdb, () => item.id);
    for (final key in _keysOf(item.name, item.year)) {
      if (needed.contains(key.text)) {
        (byText[key.text] ??= []).add((item: item, year: key.year));
      }
    }
  }

  return [
    for (final w in wanted)
      byTmdb[w.tmdbId] ??
          _pick(byText[foldTitle(w.title)], w) ??
          (w.original == null ? null : _pick(byText[foldTitle(w.original!)], w)),
  ];
}

String? _pick(List<({LibraryTitle item, int? year})>? candidates, WantedTitle w) {
  if (candidates == null) return null;
  String? sameYear, unknownYear;
  for (final c in candidates) {
    // Un anno di scarto è normale: uscita in patria e uscita in Italia.
    if (c.year != null && w.year != null) {
      if ((c.year! - w.year!).abs() <= 1) sameYear ??= c.item.id;
    } else {
      unknownYear ??= c.item.id;
    }
  }
  if (sameYear != null) return sameYear;
  // Senza anno ci si fida del nome solo se è l'unico: con "Dune" del 1984 in
  // lista e un "Dune" senza data non si può sapere quale sia.
  final otherYears = candidates.any((c) => c.year != null && w.year != null);
  return otherYears ? null : unknownYear;
}
