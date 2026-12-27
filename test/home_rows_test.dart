import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/data/models/series_item.dart';
import 'package:broken_iptv/data/models/vod_item.dart';
import 'package:broken_iptv/data/services/discover_service.dart';
import 'package:broken_iptv/state/home_providers.dart';

VodItem _film(int n, {String? name, int added = 0, double? rating}) => VodItem(
    streamId: '$n',
    name: name ?? 'IT - Film ${_words[n]} (2024) 4K',
    categoryId: '1',
    added: added,
    rating: rating);

const _words = ['zero', 'uno', 'due', 'tre', 'quattro', 'cinque', 'sei', 'sette'];

DiscoverItem _pick(int n, {bool isSeries = false}) => DiscoverItem(
    isSeries: isSeries, tmdbId: '$n', title: 'Film ${_words[n]}', year: 2024, posterPath: '/$n.jpg');

void main() {
  test('si consiglia solo ciò che è nella playlist, nell\'ordine della classifica', () {
    final rows = buildHomeRows(
      movies: [_film(1), _film(2), _film(3)],
      series: const [],
      discover: [
        DiscoverSection(title: 'Di tendenza', items: [_pick(3), _pick(5), _pick(1), _pick(2)]),
      ],
    );
    expect(rows.single.title, 'Di tendenza');
    expect(rows.single.cards.map((c) => c.id), ['3', '1', '2']);
    expect(rows.single.cards.first.title, 'Film tre', reason: 'il titolo pulito, non "IT - … 4K"');
    expect(rows.single.cards.first.posterUrl, contains('/3.jpg'));
  });

  test('un film non si spaccia per serie, e viceversa', () {
    final rows = buildHomeRows(
      movies: [_film(1), _film(2), _film(3)],
      series: const [],
      discover: [
        DiscoverSection(title: 'Serie', items: [for (var i = 1; i < 4; i++) _pick(i, isSeries: true)]),
      ],
    );
    expect(rows, isEmpty);
  });

  test('niente doppioni fra le righe, e le righe misere non compaiono', () {
    final rows = buildHomeRows(
      movies: [for (var i = 1; i < 8; i++) _film(i)],
      series: const [],
      discover: [
        DiscoverSection(title: 'A', items: [_pick(1), _pick(2), _pick(3)]),
        DiscoverSection(title: 'B', items: [_pick(1), _pick(2), _pick(4), _pick(5)]),
        DiscoverSection(title: 'C', items: [_pick(3), _pick(4), _pick(5), _pick(6), _pick(7)]),
      ],
    );
    expect(rows.map((r) => r.title), ['A', 'C']);
    expect(rows.last.cards.map((c) => c.id), ['4', '5', '6', '7']);
  });

  test('senza classifiche la Home vive della playlist', () {
    final rows = buildHomeRows(
      movies: [
        for (var i = 1; i < 6; i++) _film(i, added: i, rating: i.toDouble()),
        _film(6, name: 'Film cinque HD', added: 9, rating: 10),
      ],
      series: const [SeriesItem(seriesId: 's', name: 'Sola', categoryId: '1', added: 3)],
      discover: const [],
    );
    expect(rows.map((r) => r.title), ['Film più votati', 'Ultimi film aggiunti']);
    expect(rows.first.cards.first.id, '5', reason: 'il 10 tondo non fa testo');
    expect(rows.last.cards.first.id, '6');
  });

  test('una risposta storta non fa esplodere niente', () {
    expect(parseDiscover('<html>'), isEmpty);
    expect(parseDiscover('{"sections":3}'), isEmpty);
    final ok = parseDiscover(jsonEncode({
      'sections': [
        {'title': 'A', 'items': [{'k': 'tv', 'id': 1, 't': 'X', 'y': 2020}, {'boh': 1}, 7]},
        'no',
      ],
    }));
    expect(ok.single.items.single.isSeries, isTrue);
    expect(ok.single.items.single.year, 2020);
  });
}
