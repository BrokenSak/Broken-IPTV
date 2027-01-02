import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/core/reconnect_policy.dart';
import 'package:broken_iptv/data/services/seek_memory.dart';
import 'package:broken_iptv/data/services/storage_service.dart';

void main() {
  group('isCached', () {
    const state = '{"cache-end":80,"seekable-ranges":[{"start":0.0,"end":47.9},{"start":60,"end":80}]}';
    bool at(int s) => isCached(state, Duration(seconds: s));

    test('solo dentro a quello che c\'è già', () {
      expect([at(0), at(30), at(60), at(79)], everyElement(isTrue));
      expect([at(47), at(55), at(80), at(500)], everyElement(isFalse));
    });

    test('una risposta strana vuol dire no', () {
      for (final s in ['', 'boh', '[]', '{}', '{"seekable-ranges":3}', '{"seekable-ranges":[1,{"start":"a"}]}']) {
        expect(isCached(s, Duration.zero), isFalse, reason: s);
      }
    });
  });

  group('SeekMemory', () {
    late Directory tmp;
    setUpAll(() async {
      tmp = Directory.systemTemp.createTempSync('broken_iptv_seek');
      await StorageService.init(testPath: tmp.path);
    });
    setUp(() => StorageService.prefsBox.delete('seek_by_reopening'));

    test('ricorda il server, non il video né chi guarda', () {
      SeekMemory.refused('http://uno.test:8080/movie/utente/segreta/1.mkv|User-Agent=x');
      expect(SeekMemory.mustReopen('http://uno.test:8080/series/a/b/2.mp4'), isTrue);
      expect(SeekMemory.mustReopen('http://due.test/movie/a/b/1.mkv'), isFalse);
      expect('${StorageService.prefsBox.get('seek_by_reopening')}', isNot(contains('segreta')));
    });

    test('dopo una settimana ci riprova', () {
      final old = DateTime.now().subtract(const Duration(days: 8)).millisecondsSinceEpoch;
      StorageService.prefsBox.put('seek_by_reopening', {'uno.test': old});
      expect(SeekMemory.mustReopen('http://uno.test/1.mkv'), isFalse);
      SeekMemory.refused('http://uno.test/1.mkv');
      expect(SeekMemory.mustReopen('http://uno.test/1.mkv'), isTrue);
    });

    test('un file scaricato non c\'entra', () {
      SeekMemory.refused(r'C:\video\film.mkv');
      expect(SeekMemory.mustReopen(r'C:\video\film.mkv'), isFalse);
    });
  });

  test('il motore scrive così quando uno spostamento fallisce', () {
    expect(isSeekFailure('Seek failed (to 14427803, size -40)'), isTrue);
    expect(isSeekFailure('Cannot seek in this stream.'), isFalse);
  });
}
