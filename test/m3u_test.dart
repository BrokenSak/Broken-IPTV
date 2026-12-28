import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/data/services/epg_store.dart';
import 'package:broken_iptv/data/services/m3u_parser.dart';
import 'package:broken_iptv/data/services/m3u_source.dart';
import 'package:broken_iptv/state/resume.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.reply);

  String Function() reply;
  int calls = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream,
      Future<void>? cancelFuture) async {
    calls++;
    return ResponseBody.fromString(reply(), 200);
  }

  @override
  void close({bool force = false}) {}
}

String _entry(String name, String url, {String attrs = 'group-title="G"'}) =>
    '#EXTINF:-1 $attrs,$name\n$url\n';

void main() {
  test('HD e 4K con lo stesso tvg-id aprono ciascuno il suo indirizzo', () {
    final p = parseM3u('#EXTM3U\n'
        '${_entry('Uno HD', 'http://h/hd', attrs: 'tvg-id="uno.it"')}'
        '${_entry('Uno 4K', 'http://h/4k', attrs: 'tvg-id="uno.it"')}');
    expect(p.channels.map((c) => p.urls[c.streamId]), ['http://h/hd', 'http://h/4k']);
    expect(p.channels.map((c) => c.epgChannelId), everyElement('uno.it'));
    expect(p.channels.first.streamId, 'uno.it',
        reason: 'i preferiti salvati col tvg-id devono restare validi');
  });

  test('un titolo nuovo in cima non sposta gli id degli altri', () {
    final film = _entry('Film A', 'http://h/a.mkv');
    final canale = _entry('Canale A', 'http://h/a.ts');
    final before = parseM3u('$film$canale');
    final after = parseM3u('${_entry('Nuovo', 'http://h/n.mkv')}'
        '${_entry('Canale nuovo', 'http://h/n.ts')}$film$canale');
    expect(after.urls[before.movies.single.streamId], 'http://h/a.mkv');
    expect(after.urls[before.channels.single.streamId], 'http://h/a.ts');
  });

  test('gli episodi diventano serie', () {
    final p = parseM3u('${_entry('La casa S01 E02 - Il ritorno', 'http://h/2.mkv')}'
        '${_entry('La casa S01E01', 'http://h/1.mkv')}'
        '${_entry('La Casa 2x01', 'http://h/3.mp4')}'
        '${_entry('Apollo 13', 'http://h/f.mkv')}');
    expect(p.movies.single.name, 'Apollo 13');
    final detail = p.series[p.seriesItems.single.seriesId]!;
    expect(detail.name, 'La casa');
    expect(detail.episodesBySeason[1]!.map((e) => e.title), ['Episodio 1', 'Il ritorno']);
    expect(p.urls[detail.episodesBySeason[2]!.single.id], 'http://h/3.mp4');
  });

  test('una virgola nel nome non lo taglia', () {
    final p = parseM3u('${_entry('Io, robot', 'http://h/1.mkv', attrs: 'group-title="A, B"')}'
        '#EXTINF:-1,Uno, due\nhttp://h/2.mkv\n');
    expect(p.movies.map((m) => m.name), ['Io, robot', 'Uno, due']);
    expect(p.movies.first.categoryId, 'A, B');
  });

  test('"4x4" è un\'auto, non la stagione 4', () {
    final p = parseM3u('${_entry('Avventura 4x4', 'http://h/1.mkv')}'
        '${_entry('Avventura 4x05', 'http://h/2.mkv')}');
    expect(p.movies.single.name, 'Avventura 4x4');
    expect(p.series.values.single.episodesBySeason[4]!.single.episodeNum, 5);
  });

  test('la stessa serie in due categorie non si mescola', () {
    String episode(String group, String url) =>
        _entry('La casa S01E01', url, attrs: 'group-title="$group"');
    final p = parseM3u(
        '${episode('Italiano', 'http://h/it.mkv')}${episode('Inglese', 'http://h/en.mkv')}');
    expect(p.seriesItems.map((s) => s.categoryId), ['Italiano', 'Inglese']);
    expect([
      for (final s in p.seriesItems)
        for (final e in p.series[s.seriesId]!.episodesBySeason[1]!) p.urls[e.id],
    ], ['http://h/it.mkv', 'http://h/en.mkv']);
    expect(p.seriesItems.first.seriesId,
        parseM3u(episode('Italiano', 'http://h/it.mkv')).seriesItems.single.seriesId,
        reason: 'i preferiti salvati devono restare validi');
  });

  test('una serie divisa per stagioni, o con le ultime in «Novità», resta una', () {
    String season(int n, String group, {int episodes = 8}) => [
          for (var i = 1; i <= episodes; i++)
            _entry('La casa S0${n}E0$i', 'http://h/$group/$n-$i.mkv',
                attrs: 'group-title="$group"'),
        ].join();
    final p = parseM3u('${_entry('La casa S02E08', 'http://h/n.mkv', attrs: 'group-title="Novità"')}'
        '${season(1, 'Stagione 1')}${season(2, 'Stagione 2')}${season(1, 'Inglese')}');
    final [all, english] = p.seriesItems;
    expect(all.categoryId, 'Novità');
    expect(p.series[all.seriesId]!.episodesBySeason.map((s, e) => MapEntry(s, e.length)),
        {1: 8, 2: 9});
    expect(english.categoryId, 'Inglese');
    expect(p.series[english.seriesId]!.episodesBySeason[1], hasLength(8));
  });

  test('le serie restano nell\'ordine del file, anche quelle in due categorie', () {
    String one(String name, String group) =>
        _entry('$name S01E01', 'http://h/$group/$name.mkv', attrs: 'group-title="$group"');
    final p = parseM3u('${one('Prima', 'A')}${one('Seconda', 'B')}${one('Prima', 'C')}');
    expect(p.seriesItems.map((s) => '${s.name} ${s.categoryId}'),
        ['Prima A', 'Seconda B', 'Prima C']);
  });

  test('intestazioni chieste dal server: nell\'indirizzo o in una riga a parte', () {
    final p = parseM3u('${_entry('Uno', 'http://h/1.ts|User-Agent=App%201&Referer=http://r/')}'
        '#EXTINF:-1,Due\n'
        '#EXTVLCOPT:http-user-agent=App 2/3 (X; Y)\n'
        '#EXTVLCOPT:http-referrer=http://r/?a=1&b=2\n'
        'http://h/2.ts\n'
        '${_entry('Tre', 'http://h/3.ts')}'
        '${_entry('Film', 'http://h/f.mkv|User-Agent=X')}');
    expect(p.channels.map((c) {
      final (address, headers) = splitStreamUrl(p.urls[c.streamId]!);
      return '$address $headers';
    }), [
      'http://h/1.ts {User-Agent: App 1, Referer: http://r/}',
      'http://h/2.ts {User-Agent: App 2/3 (X; Y), Referer: http://r/?a=1&b=2}',
      'http://h/3.ts {}',
    ]);
    expect(p.movies.single.containerExtension, 'mkv');
    expect(splitStreamUrl('http://h/1.ts|User-Agent=100%').$1, 'http://h/1.ts');
  });

  test('un riempitivo al posto del canale della guida non è un canale della guida', () {
    final p = parseM3u('${_entry('Uno', 'http://h/1.ts', attrs: 'tvg-id="N/A"')}'
        '${_entry('Due', 'http://h/2.ts', attrs: 'TVG-ID="due.it"')}');
    expect(p.channels.map((c) => c.epgChannelId), [null, 'due.it']);
  });

  test('accenti di una lista vecchia, e una pagina che non è una lista', () {
    final text = _entry('Perché no', 'http://h/1.mkv');
    expect(parseM3uBytes(latin1.encode(text)).movies.single.name, 'Perché no');
    expect(parseM3uBytes(utf8.encode(text)).movies.single.name, 'Perché no');
    expect(parseM3uBytes(latin1.encode(text)).movies.single.streamId,
        parseM3u(_entry('Perch\uFFFD no', 'http://h/1.mkv')).movies.single.streamId,
        reason: 'gli id salvati con la 1.18 venivano dal nome con l\'accento rotto');
    expect(() => parseM3uBytes(utf8.encode('<html>Errore</html>')), throwsException);
  });

  test('i canali non aspettano la guida, e una pagina d\'errore si ritenta', () async {
    var body = '<html>errore</html>';
    final adapter = _Adapter(() => body);
    var guides = 0;
    final source = M3uSource(
      m3uUrl: 'http://x/a.m3u',
      dio: Dio()..httpClientAdapter = adapter,
      epgStore: EpgStore(fetch: () async {
        guides++;
        return null;
      }),
    );
    await expectLater(source.load(), throwsA(anything));
    body = _entry('Uno', 'http://h/1.ts', attrs: 'tvg-id="uno"');
    await source.load();
    expect(source.liveStreamUrl('uno'), 'http://h/1.ts');
    expect(guides, 0);
    expect(await source.getShortEpg('uno'), isEmpty);
    expect(guides, 1);
  });

  test('un film salvato si riapre con l\'indirizzo di adesso', () async {
    final source = M3uSource(
      m3uUrl: 'http://x/a.m3u',
      dio: Dio()
        ..httpClientAdapter = _Adapter(() => _entry('Film A', 'http://nuovo/a.mkv')),
    );
    await source.load();
    final id = (await source.getVodStreams()).single.streamId;
    expect(currentStreamUrl(source, stored: 'http://vecchio/a.mkv', vodId: id),
        'http://nuovo/a.mkv');
    expect(currentStreamUrl(source, stored: 'http://vecchio/z.mkv', vodId: 'sparito'),
        'http://vecchio/z.mkv');
    expect(currentStreamUrl(null, stored: 'http://vecchio/a.mkv', vodId: id),
        'http://vecchio/a.mkv');
  });
}
