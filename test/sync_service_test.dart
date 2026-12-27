import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/data/services/sync_crypto.dart';
import 'package:broken_iptv/data/services/sync_service.dart';

const _code = 'ABCDEFGHJKLM';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.status, this.body, this.headers);

  final int status;
  final String body;
  final Map<String, List<String>> headers;
  RequestOptions? last;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream,
      Future<void>? cancelFuture) async {
    last = options;
    return ResponseBody.fromString(body, status, headers: headers);
  }

  @override
  void close({bool force = false}) {}
}

(SyncService, _FakeAdapter) _replying(int status, String body, {String? etag}) {
  final adapter = _FakeAdapter(status, body, {
    if (etag != null) 'etag': [etag],
  });
  return (SyncService(dio: Dio()..httpClientAdapter = adapter), adapter);
}

void main() {
  group('cifratura', () {
    final payload = {
      'progress': {
        'vod:1': {'url': 'http://host/movie/mario/segreta/1.mkv', 'updatedAt': 1},
      },
    };

    test('id e chiave sono stabili e distinti (cambiarli scollega tutti)', () async {
      final keys = await deriveSyncKeys(_code);
      expect(keys.id, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(keys.id, '13a8a1d2f6ef1406d9a5ae8fef5290932d365b08bf486124fb8043430a6cac14');
      expect(keys.key, hasLength(32));
      expect((await deriveSyncKeys('MNPQRSTUVWXY')).id, isNot(keys.id));
    });

    test('andata e ritorno', () async {
      final keys = await deriveSyncKeys(_code);
      expect(await decryptSyncPayload(await encryptSyncPayload(payload, keys), keys), payload);
    });

    test('un altro codice non apre il blob', () async {
      final data = await encryptSyncPayload(payload, await deriveSyncKeys(_code));
      final other = await deriveSyncKeys('MNPQRSTUVWXY');
      expect(() => decryptSyncPayload(data, other), throwsA(anything));
    });
  });

  group('richieste', () {
    test('404 = niente di salvato, non un errore', () async {
      final (service, _) = _replying(404, '{"error":"empty"}');
      expect(await service.fetch(endpoint: 'https://x', code: _code), isNull);
    });

    test('500 e corpi illeggibili sono errori, mai "vuoto"', () async {
      final (broken, _) = _replying(500, 'boom');
      expect(broken.fetch(endpoint: 'https://x', code: _code), throwsA(isA<DioException>()));
      // Se passasse per vuoto, il giro dopo sovrascriverebbe i dati veri.
      final (garbage, _) = _replying(200, '{"v":2,"data":"QUJD"}', etag: '"1"');
      expect(garbage.fetch(endpoint: 'https://x', code: _code), throwsA(anything));
    });

    test('né il codice né le credenziali escono dal dispositivo', () async {
      final (service, adapter) = _replying(200, '{"ok":true}');
      await service.push(
        endpoint: 'https://x/',
        code: _code,
        blob: {'url': 'http://host/movie/mario/segreta/1.mkv'},
        etag: null,
      );
      final sent = '${adapter.last!.uri} ${adapter.last!.headers} ${adapter.last!.data}';
      expect(sent, isNot(contains(_code)));
      expect(sent, isNot(contains('segreta')));
      final data = (jsonDecode(adapter.last!.data as String) as Map)['data'] as String;
      expect(latin1.decode(base64Decode(data)), isNot(contains('segreta')));
    });

    test('la scrittura porta la versione letta; 412 è un conflitto', () async {
      final (service, adapter) = _replying(412, '{"error":"conflict"}');
      Future<void> push(String? etag) =>
          service.push(endpoint: 'https://x', code: _code, blob: const {}, etag: etag);

      await expectLater(push('"7"'), throwsA(isA<SyncConflictException>()));
      expect(adapter.last!.headers['If-Match'], '"7"');
      await expectLater(push(null), throwsA(isA<SyncConflictException>()));
      expect(adapter.last!.headers['If-None-Match'], '*');
    });
  });
}
