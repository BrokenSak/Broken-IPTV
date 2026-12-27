import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/core/title_match.dart';

/// Il nome di playlist corrisponde al titolo consigliato?
bool _same(String inList, String title, {String? original, int? year, int? listYear}) =>
    matchTitles(
      [(id: 'x', name: inList, year: listYear, tmdbId: null)],
      [(tmdbId: '1', title: title, original: original, year: year)],
    ).single ==
    'x';

void main() {
  test('i nomi veri delle playlist si riconoscono', () {
    expect(_same('IT - Dune: Parte Due (2024) 4K', 'Dune - Parte due', year: 2024), isTrue);
    expect(_same('[IT] Oppenheimer (2023) FHD HEVC', 'Oppenheimer', year: 2023), isTrue);
    expect(_same('|IT| Perfetti sconosciuti', 'Perfetti sconosciuti', year: 2016), isTrue);
    expect(_same('4K-IT - Avatar - La via dell\'acqua 2022', 'Avatar: La via dell’acqua', year: 2022), isTrue);
    expect(_same('Il Padrino ITA 1080p', 'Il padrino', year: 1972), isTrue);
    expect(_same('LA VITA È BELLA', 'La vita è bella', year: 1997), isTrue);
    expect(_same('The Godfather (1972)', 'Il padrino', original: 'The Godfather', year: 1972), isTrue);
    expect(_same('EN| Breaking Bad', 'Breaking Bad', year: 2008), isTrue);
  });

  test('parole che sembrano etichette ma sono il titolo', () {
    expect(_same('IT (2017)', 'It', year: 2017), isTrue);
    expect(_same('IT - Capitolo due (2019)', 'It - Capitolo due', year: 2019), isTrue);
    expect(_same('Wonder Woman 1984', 'Wonder Woman 1984', year: 2020), isTrue);
    expect(_same('Blade Runner 2049 (2017)', 'Blade Runner 2049', year: 2017), isTrue);
    expect(_same('1917', '1917', year: 2019), isTrue);
  });

  test('titoli diversi restano diversi', () {
    expect(_same('Dune (1984)', 'Dune', year: 2021), isFalse);
    expect(_same('Il Padrino - Parte II (1974)', 'Il padrino', year: 1972), isFalse);
    expect(_same('Avatar', 'Avatar: La via dell\'acqua', year: 2022), isFalse);
    expect(_same('Joker', 'Joker', year: 2019, listYear: 2012), isFalse);
  });

  test('un anno di scarto va bene (uscita in Italia)', () {
    expect(_same('Parasite (2020)', 'Parasite', year: 2019), isTrue);
    expect(_same('Parasite (2022)', 'Parasite', year: 2019), isFalse);
  });

  test('fra più voci vince quella dell\'anno giusto; nel dubbio nessuna', () {
    LibraryTitle t(String id, String name, {String? tmdb}) =>
        (id: id, name: name, year: null, tmdbId: tmdb);
    const dune = (tmdbId: '438631', title: 'Dune', original: null, year: 2021);
    expect(matchTitles([t('a', 'Dune (1984)'), t('b', 'Dune (2021)')], [dune]), ['b']);
    expect(matchTitles([t('a', 'Dune (1984)'), t('b', 'Dune')], [dune]), [null]);
    expect(matchTitles([t('a', 'Dune (2021)'), t('b', 'Qualcosa', tmdb: '438631')], [dune]), ['b'],
        reason: 'l\'id TMDB del pannello, se c\'è, vale più del nome');
  });

  test('regge una playlist enorme', () {
    final library = [
      for (var i = 0; i < 60000; i++)
        (id: '$i', name: 'IT - Film numero $i (20${10 + i % 15}) 4K', year: null, tmdbId: null),
    ];
    final watch = Stopwatch()..start();
    final found = matchTitles(library, [
      for (var i = 0; i < 400; i++)
        (tmdbId: '$i', title: 'Film numero ${i * 100}', original: null, year: 2010 + i * 100 % 15),
    ]);
    expect(found, everyElement(isNotNull));
    printOnFailure('${watch.elapsedMilliseconds} ms');
    expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
  });
}
