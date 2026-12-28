import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/data/services/update_service.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  ResponseBody Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

/// The version check is a plain build-number comparison; the artifact picked
/// depends on the platform. Both are pure (updateFromJson) and tested here.
void main() {
  Map<String, dynamic> json(int build) => {
        'build': build,
        'version': '9.9.9',
        'notes': 'nuove cose',
        'apk': 'https://x/BrokenIPTV.apk',
        'exe': 'https://x/BrokenIPTV.exe',
      };

  test('offers the update only when the published build is newer', () {
    expect(updateFromJson(json(5), 4), isNotNull);
    expect(updateFromJson(json(5), 5), isNull, reason: 'same build = no update');
    expect(updateFromJson(json(5), 6), isNull, reason: 'older remote = no update');
  });

  test('picks the APK on mobile and the EXE on Windows', () {
    expect(updateFromJson(json(5), 1, isWindows: false)!.downloadUrl, endsWith('.apk'));
    expect(updateFromJson(json(5), 1, isWindows: true)!.downloadUrl, endsWith('.exe'));
  });

  test('carries version and notes through', () {
    final info = updateFromJson(json(7), 1)!;
    expect(info.build, 7);
    expect(info.version, '9.9.9');
    expect(info.notes, 'nuove cose');
  });

  test('malformed json yields no update (never throws)', () {
    expect(updateFromJson(const {}, 1), isNull);
    expect(updateFromJson(const {'build': 'x'}, 1), isNull);
    // build present but the platform artifact URL missing.
    expect(updateFromJson(const {'build': 9}, 1, isWindows: false), isNull);
  });

  group('impronta del file', () {
    // sha256 di "buono"
    const hash = '91f5402398bd564c3e298af0180afa95df26c7be2519e121ae4bcfa9f9cbec4a';
    Future<bool> download(String body, String? expected) async {
      final dir = Directory.systemTemp.createTempSync('update');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}${Platform.pathSeparator}app.apk';
      final service = UpdateService(
        dio: Dio()
          ..httpClientAdapter = _FakeAdapter((_) => ResponseBody.fromString(body, 200)),
      );
      final info = UpdateInfo(
          build: 9, version: '9', notes: '', downloadUrl: 'https://x/a', sha256: expected);
      try {
        await service.download(info, path);
        return true;
      } on UpdateMismatchException {
        expect(File(path).existsSync(), isFalse, reason: 'non deve restare lì da aprire');
        return false;
      }
    }

    test('passa solo il file pubblicato', () async {
      expect(await download('buono', hash), isTrue);
      expect(await download('manomesso', hash), isFalse);
      expect(await download('buono', null), isFalse);
    });

    test('il file già buono non si riscarica, uno rovinato sì', () async {
      final dir = Directory.systemTemp.createTempSync('update');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}${Platform.pathSeparator}app.apk';
      var requests = 0;
      final service = UpdateService(
        dio: Dio()
          ..httpClientAdapter = _FakeAdapter((_) {
            requests++;
            return ResponseBody.fromString('buono', 200);
          }),
      );
      const info = UpdateInfo(
          build: 9, version: '9', notes: '', downloadUrl: 'https://x/a', sha256: hash);
      await service.download(info, path);
      await service.download(info, path);
      expect(requests, 1);
      File(path).writeAsStringSync('a metà');
      await service.download(info, path);
      expect(requests, 2);
      expect(File(path).readAsStringSync(), 'buono');
    });

    test('si legge quella della piattaforma, e solo se è un\'impronta', () {
      final j = {...json(5), 'apkSha256': hash.toUpperCase(), 'exeSha256': 'boh'};
      expect(updateFromJson(j, 1, isWindows: false)!.sha256, hash);
      expect(updateFromJson(j, 1, isWindows: true)!.sha256, isNull);
    });
  });

  group('check() over the wire', () {
    const body = '{"build":9,"version":"9.9.9","notes":"n",'
        '"apk":"https://x/BrokenIPTV.apk","exe":"https://x/BrokenIPTV.exe"}';

    UpdateService serviceReturning(String payload, {String? contentType}) {
      final dio = Dio()
        ..httpClientAdapter = _FakeAdapter((_) => ResponseBody.fromString(
              payload,
              200,
              headers: contentType == null
                  ? null
                  : {Headers.contentTypeHeader: [contentType]},
            ));
      return UpdateService(dio: dio);
    }

    test('parses version.json served as text/plain', () async {
      // ⚠️ REGRESSION: this is exactly what raw.githubusercontent returns for
      // a .json file. dio does NOT auto-decode a non-JSON content type, so the
      // old code got a String, failed its `is Map` check and reported "no
      // update" forever — the 1.2.0 updater never fired once. The pure
      // updateFromJson tests above all passed while it was broken, which is
      // why this one has to go through check().
      final service = serviceReturning(body, contentType: 'text/plain; charset=utf-8');
      expect(await service.check(1), isTrue);
      expect(service.latest?.build, 9);
    });

    test('parses it when served as application/json too', () async {
      final service = serviceReturning(body, contentType: 'application/json');
      expect(await service.check(1), isTrue);
      expect(service.latest?.build, 9);
    });

    test('no update when the published build is not newer', () async {
      final service = serviceReturning(body, contentType: 'text/plain');
      expect(await service.check(9), isTrue);
      expect(service.latest, isNull);
    });

    test('garbage or an empty body never throws', () async {
      for (final junk in ['<html>404</html>', '', '[1,2,3]']) {
        final service = serviceReturning(junk, contentType: 'text/plain');
        expect(await service.check(1), isFalse, reason: junk);
        expect(service.latest, isNull);
      }
    });

    test('senza rete la novità già trovata resta', () async {
      var online = true;
      final service = UpdateService(
        dio: Dio()
          ..httpClientAdapter = _FakeAdapter((_) => online
              ? ResponseBody.fromString(body, 200)
              : throw const SocketException('niente rete')),
      );
      expect(await service.check(1), isTrue);
      online = false;
      expect(await service.check(1), isFalse);
      expect(service.latest?.build, 9);
    });
  });
}
