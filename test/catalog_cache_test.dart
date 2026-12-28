import 'dart:convert';
import 'dart:io';

import 'package:broken_iptv/data/services/catalog_cache.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fa sembrare vecchie di [age] tutte le copie in [folder].
void agePast(Directory folder, Duration age) {
  for (final f in folder.listSync(recursive: true).whereType<File>()) {
    f.setLastModifiedSync(DateTime.now().subtract(age));
  }
}

void main() {
  late Directory tmp;
  late CatalogCache cache;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('catalog_cache_test');
    cache = CatalogCache(Directory('${tmp.path}/p1'));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<String?> fresh([String key = 'a']) =>
      cache.read(key, utf8.decode, maxAge: CatalogCache.ttl);
  Future<String?> anyAge([String key = 'a']) => cache.read(key, utf8.decode);

  test('quello che si salva si rilegge, anche a pezzi grossi', () async {
    expect(await anyAge(), isNull);
    // Oltre i 256 KB si legge in un isolate.
    final big = 'Perché no? ' * 60000;
    await cache.put('a', utf8.encode('[1]'));
    await cache.put('chiave|strana?*/\\ù', utf8.encode(big));
    expect(await fresh(), '[1]');
    expect(await fresh('chiave|strana?*/\\ù'), big);
    expect(cache.folder.listSync().map((f) => f.path), everyElement(isNot(endsWith('.tmp'))));
  });

  test('scaduta non è fresca, ma resta di riserva', () async {
    await cache.put('a', utf8.encode('[1]'));
    agePast(tmp, const Duration(hours: 25));
    expect(await fresh(), isNull);
    expect(await anyAge(), '[1]');
  });

  test('salvata con l\'orologio avanti di giorni, non dura giorni', () async {
    await cache.put('a', utf8.encode('[1]'));
    agePast(tmp, const Duration(days: -3));
    expect(await fresh(), isNull);
  });

  test('"Aggiorna lista" le fa scadere, la guida no', () async {
    await cache.put('a', utf8.encode('[1]'));
    final guide = cache.guide('http://h/xmltv.php');
    await writeCached(guide, utf8.encode('<tv/>'));

    await cache.expire();
    expect(await fresh(), isNull);
    expect(await anyAge(), '[1]');
    expect(await readCached(guide, utf8.decode, maxAge: CatalogCache.ttl), '<tv/>');

    // Premerlo dieci volte col pannello giù non la invecchia di dieci giorni.
    for (var i = 0; i < 10; i++) {
      await cache.expire();
    }
    expect(await cache.read('a', utf8.decode, maxAge: const Duration(days: 2)), '[1]');

    await cache.put('a', utf8.encode('[2]'));
    expect(await fresh(), '[2]');
  });

  test('prune toglie solo quello che non si rinnova da un mese', () async {
    await cache.put('vecchia', utf8.encode('[1]'));
    agePast(tmp, const Duration(days: 40));
    await cache.put('a', utf8.encode('[2]'));
    await cache.prune();
    expect(await anyAge('vecchia'), isNull);
    expect(await anyAge(), '[2]');
  });

  test('una copia rovinata o un disco che non va non lanciano', () async {
    await cache.put('a', utf8.encode('[1'));
    expect(await cache.read('a', (b) => jsonDecode(utf8.decode(b))), isNull);

    // Al posto della cartella c'è un file: non si può né scrivere né leggere.
    final blocked = File('${tmp.path}/file')..writeAsStringSync('x');
    final broken = CatalogCache(Directory(blocked.path));
    await broken.put('a', utf8.encode('[1]'));
    expect(await broken.read('a', utf8.decode), isNull);
    await broken.expire();
    await broken.prune();
    await broken.clear();
  });
}
