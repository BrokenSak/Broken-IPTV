/// Riconoscere lo stesso titolo scritto in due modi.
///
/// Nelle playlist i nomi hanno attorno di tutto — "IT - Dune: Parte Due (2024)
/// 4K HEVC" — e bisogna ricondurli a "Dune - Parte due" del 2024. Nel dubbio si
/// rinuncia: un consiglio in meno non si nota, uno che apre il film sbagliato sì.
library;

import 'dart:math' show max;

/// Un titolo della playlist.
typedef LibraryTitle = ({String id, String name, int? year, String? tmdbId});

/// Un titolo consigliato, con le sue varianti di nome.
typedef WantedTitle = ({String tmdbId, String title, String? original, int? year});

typedef _Key = ({String text, int? year});

// La barra racchiude un'etichetta solo in testa ("|IT| Dune"): in "IT | Dune | 4K"
// in mezzo c'è il titolo.
final _brackets = RegExp(r'^\s*\|[^|]*\||[\[({][^\])}]*[\])}]');
final _bracketYear = RegExp(r'[\[(]\s*((?:19|20)\d{2})\s*[\])]');
final _trailingYear = RegExp(r'^(.*\S)[\s\-–_.]+((?:19|20)\d{2})$');
final _prefix = RegExp(
    r'^\s*(?:(?:ITA?|ENG?)\s*[\-–:|]\s*'
    r'|[A-Z0-9+]{2,9}(?:[\-/ ][A-Z0-9+]{2,9})?\s*(?:[|•●▎✦★»]\s*|[\-–:]\s+))(?=\S)');
final _quality = RegExp(
  r'\b(?:4k|8k|uhd|fhd|full ?hd|hdr10\+?|hdr|dv|hevc|h\.?26[45]|x26[45]|2160p|1080p|720p|480p|'
  r'web-?dl|web-?rip|blu-?ray|bd-?rip|dvd-?rip|hd-?cam|multi|dual audio)\b',
  caseSensitive: false,
);
final _upperTag = RegExp(r'\s(?:HD|SD|ITA|ENG|SUB|VOSE?|LAT|MULTI|CAM|TS)(?=\s|$)');
final _tailTag =
    RegExp(r'(?:[\s\-–_.|:]+(?:hd|sd|sub|ita|eng|multi))+$', caseSensitive: false);
final _tail = RegExp(r'[\s\-–_.|:]+$');

final _italianTag = RegExp(r'\b(?:ITA?|ITALIANO?)\b');
final _poorTag = RegExp(r'\b(?:(?:HD-?)?(?:CAM|TS)|SUB|VOSE?)\b');
final _foreignTag = RegExp(
    r'^\W*(?:ENG?|UK|US|FR|DE|GER|ESP?|LAT|PT|BR|PL|TR|AR|RU|RO|NL|GR|AL|SE|DK|NO|FI|IN)'
    r'\s*[\-–:|\])•●▎✦★»]');

/// Fra più copie dello stesso titolo vince quella che ti aspetti: italiana, non
/// ripresa in sala, non sottotitolata. Più è basso, meglio è.
int _rank(String name) =>
    (_poorTag.hasMatch(name) ? 4 : 0) +
    (_foreignTag.hasMatch(name) ? 2 : 0) +
    (_italianTag.hasMatch(name) ? 0 : 1);

LibraryTitle _better(LibraryTitle? a, LibraryTitle b) =>
    a == null || _rank(b.name) < _rank(a.name) ? b : a;
final _notWord = RegExp(r'[^a-z0-9]+');
final _notLetter = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
// Anche gli accenti scritti come segno a sé ("e" + "´").
final _joiner = RegExp("['’`\u0300-\u036f]");
final _accented = RegExp('[${_accents.keys.join()}]');

const _accents = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ç': 'c',
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
  'ñ': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ý': 'y', 'æ': 'ae', 'œ': 'oe', 'ß': 'ss',
};

/// Solo lettere e numeri, minuscoli e senza accenti.
String foldTitle(String s) => _fold(s, _notWord);

/// Come [foldTitle], ma tiene le lettere di ogni alfabeto: è per la ricerca,
/// dove chi ha canali arabi o russi li scrive così.
String foldForSearch(String s) => _fold(s, _notLetter);

String _fold(String s, RegExp separator) => s
    .toLowerCase()
    .replaceAllMapped(_accented, (m) => _accents[m[0]]!)
    // L'apostrofo unisce ("L'uomo"), tutto il resto separa.
    .replaceAll(_joiner, '')
    .replaceAll(separator, ' ')
    .trim();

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

  for (final text in _readings(name)) {
    for (final t in {text, text.replaceFirst(_tailTag, '')}) {
      add(t, year);
      if (year == null) {
        final m = _trailingYear.firstMatch(t);
        if (m != null) add(m[1]!, int.parse(m[2]!));
      }
    }
  }
  return keys;
}

/// Il nome con e senza le etichette in testa, sempre senza qualità.
Set<String> _readings(String name) {
  final bare = name.replaceAll(_brackets, ' ');
  // Le etichette possono essere due: "IT - NF - Dune".
  final once = bare.replaceFirst(_prefix, '');
  return {bare, once, once.replaceFirst(_prefix, '')}.map((start) {
    var text = start.replaceAll(_quality, ' ');
    // In un titolo tutto maiuscolo un'etichetta può essere una parola ("THE CAM
    // GIRL"): lì vale solo in coda.
    if (text != text.toUpperCase()) text = text.replaceAll(_upperTag, ' ');
    return text.trimRight().replaceFirst(_tail, '');
  }).toSet();
}

/// Cosa scrivere in una ricerca per trovare [name], in ordine: prima con quello
/// che c'è in testa, che può essere titolo ("CSI: Miami"), poi senza ("IT - Dark").
List<String> searchTitles(String name) => {
      for (final text in _readings(name))
        text
            .replaceFirst(_tailTag, '')
            .replaceFirstMapped(_trailingYear, (m) => m[1]!)
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim(),
    }.where((t) => t.isNotEmpty).toList();

/// Una serie trovata cercando per nome, con quanti l'hanno votata.
typedef FoundSeries = ({WantedTitle title, int votes});

/// Quale delle serie trovate è quella che nella playlist si chiama [name].
///
/// Fra omonime ("Ghosts" inglese e americana) decide l'anno; senza anno si va
/// con la più nota solo se lo è di gran lunga ("The Office": 5900 voti a 1000).
/// Se poi fosse l'altra, non tornerebbe la durata delle puntate.
String? pickSeries(String name, int? year, List<FoundSeries> found) {
  final library = [(id: name, name: name, year: year, tmdbId: null)];
  final matched = matchTitles(library, [for (final f in found) f.title]);
  final same = [
    for (final (i, f) in found.indexed)
      if (matched[i] != null) f,
  ]..sort((a, b) => b.votes.compareTo(a.votes));
  if (same.isEmpty) return null;
  if (same.length > 1 && same[0].votes < max(1, same[1].votes) * 4) return null;
  return same.first.title.tmdbId;
}

/// Il titolo senza lingua, qualità ed etichette: uguale per tutte le copie dello
/// stesso film.
String bareTitle(String name) {
  final key = _keysOf(name, null).lastOrNull;
  return key == null ? foldForSearch(name) : '${key.text}|${key.year ?? ''}';
}

/// Per ogni titolo cercato, l'id corrispondente nella playlist (o null).
List<String?> matchTitles(List<LibraryTitle> library, List<WantedTitle> wanted) {
  final byTmdb = <String, LibraryTitle>{};
  final wantedIds = {for (final w in wanted) w.tmdbId};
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
    if (tmdb != null && wantedIds.contains(tmdb)) {
      byTmdb[tmdb] = _better(byTmdb[tmdb], item);
    }
    for (final key in _keysOf(item.name, item.year)) {
      if (needed.contains(key.text)) {
        (byText[key.text] ??= []).add((item: item, year: key.year));
      }
    }
  }

  return [
    for (final w in wanted)
      byTmdb[w.tmdbId]?.id ??
          _pick(byText[foldTitle(w.title)], w) ??
          (w.original == null ? null : _pick(byText[foldTitle(w.original!)], w)),
  ];
}

String? _pick(List<({LibraryTitle item, int? year})>? candidates, WantedTitle w) {
  if (candidates == null) return null;
  LibraryTitle? sameYear, unknownYear;
  var otherYears = false;
  for (final c in candidates) {
    // Stesso nome, ma il pannello sa che è un altro film.
    if (c.item.tmdbId != null && c.item.tmdbId != w.tmdbId) continue;
    // Un anno di scarto è normale: uscita in patria e uscita in Italia.
    if (c.year == null || w.year == null) {
      unknownYear = _better(unknownYear, c.item);
    } else if ((c.year! - w.year!).abs() <= 1) {
      sameYear = _better(sameYear, c.item);
    } else {
      otherYears = true;
    }
  }
  // Senza anno ci si fida del nome solo se è l'unico: con "Dune" del 1984 in
  // lista e un "Dune" senza data non si può sapere quale sia.
  return (sameYear ?? (otherYears ? null : unknownYear))?.id;
}
