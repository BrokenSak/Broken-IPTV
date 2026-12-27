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
