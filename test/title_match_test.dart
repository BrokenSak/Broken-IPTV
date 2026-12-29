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

  test('i modi di scrivere le etichette', () {
    for (final name in [
      'IT | Dune | 4K', 'IT | Dune', '|IT| Dune (2021)', 'IT|Dune (2021)', 'IT:Dune (2021)',
      'IT-Dune (2021)', 'IT ✦ Dune (2021)', 'IT● Dune (2021)', '(IT) Dune (2021)',
      'Dune (2021) (IT)', 'Dune [4K] (2021)', '4K IT - Dune (2021)', 'ITALIA - Dune (2021)',
      'NETFLIX - Dune (2021)', 'IT - NF - Dune (2021)', 'IT - 4K - Dune (2021)',
      'IT - Dune - 2021', 'Dune - 2021 - 4K', 'Dune 2021 ITA', 'Dune.2021.1080p.BluRay',
      'Dune [SUB-ITA] (2021)', 'Dune ᴴᴰ (2021)', 'DUNE 2021 HD', 'DUNE HD', 'DUNE ITA',
      'Dune ita',
    ]) {
      expect(_same(name, 'Dune', year: 2021), isTrue, reason: name);
    }
    expect(_same('IT | Dune | 4K', 'It', year: 2017), isFalse);
    expect(_same('THE CAM GIRL', 'The Girl', year: 2020), isFalse);
  });

  test('fra più copie vince l\'italiana, e mai quella ripresa in sala', () {
    String? best(List<String> names, {String? tmdb}) => matchTitles(
          [for (final n in names) (id: n, name: n, year: null, tmdbId: tmdb)],
          [(tmdbId: '438631', title: 'Dune', original: null, year: 2021)],
        ).single;
    for (final tmdb in [null, '438631']) {
      expect(best(['FR - Dune (2021)', 'IT - Dune (2021)'], tmdb: tmdb), 'IT - Dune (2021)');
      expect(best(['EN - Dune (2021)', 'Dune (2021)'], tmdb: tmdb), 'Dune (2021)');
      expect(best(['Dune (2021) CAM', 'Dune (2021)'], tmdb: tmdb), 'Dune (2021)');
      expect(best(['Dune (SUB ITA) (2021)', 'Dune (2021)'], tmdb: tmdb), 'Dune (2021)');
    }
    expect(best(['Dune (2021)'], tmdb: '999'), isNull, reason: 'il pannello sa che è un altro');
  });

  test('le copie dello stesso film hanno lo stesso nome nudo', () {
    expect({'Dune 4K', 'Dune FHD', 'IT - Dune', 'Dune SUB ITA', 'DUNE HD'}.map(bareTitle).toSet(),
        hasLength(1));
    expect(bareTitle('Dune (1984)'), isNot(bareTitle('Dune (2021) 4K')));
    expect(bareTitle('Игра'), isNot(bareTitle('Дюна')));
  });

  test('cosa cercare per trovare una serie', () {
    expect(searchTitles('Dark'), ['Dark']);
    expect(searchTitles('CSI: Miami'), ['CSI: Miami', 'Miami']);
    expect(searchTitles('IT - NF - Dark (2017) 4K'), ['IT - NF - Dark', 'NF - Dark', 'Dark']);
    expect(searchTitles("L'attacco dei giganti ITA 1080p"), ["L'attacco dei giganti"]);
    expect(searchTitles('Gomorra 2014'), ['Gomorra']);
    expect(searchTitles('Игра престолов'), ['Игра престолов']);
    expect(searchTitles('[IT]'), isEmpty);
  });

  test('fra le serie trovate si sceglie solo se è chiaro quale sia', () {
    FoundSeries found(String id, String title, int? year, int votes, {String? original}) =>
        (title: (tmdbId: id, title: title, original: original, year: year), votes: votes);
    final ghosts = [found('uk', 'Ghosts', 2019, 90), found('us', 'Ghosts', 2021, 300)];
    expect(pickSeries('Ghosts (2021)', null, ghosts), 'us');
    expect(pickSeries('Ghosts', 2019, ghosts), 'uk');
    expect(pickSeries('Ghosts', null, ghosts), isNull, reason: 'tutt\'e due note');
    expect(pickSeries('Dark', null, [found('x', 'Dark', 2003, 0), found('d', 'Dark', 2017, 7000)]), 'd');
    expect(pickSeries('Dark', null, [found('x', 'Dark Matter', 2015, 7000)]), isNull);
    expect(pickSeries('IT - La Casa de Papel', null,
        [found('c', 'La casa di carta', 2017, 900, original: 'La casa de papel')]), 'c');
    expect(pickSeries('The Office', null, [
      found('uk', 'The Office (UK)', 2001, 1045, original: 'The Office'),
      found('us', 'The Office (US)', 2005, 5869, original: 'The Office'),
      found('pl', 'The Office PL', 2021, 13),
    ]), 'us');
    expect(pickSeries('CSI: Miami', null, [found('m', 'CSI: Miami', 2002, 500)]), 'm');
    expect(pickSeries('Dark', null, []), isNull);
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
