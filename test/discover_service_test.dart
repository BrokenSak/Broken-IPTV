import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/data/services/discover_service.dart';
import 'package:broken_iptv/data/services/storage_service.dart';

class _Adapter implements HttpClientAdapter {
  String? body;
  int calls = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream,
      Future<void>? cancelFuture) async {
    calls++;
    return ResponseBody.fromString(body ?? '{"error":"not_available"}', body == null ? 404 : 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('elenco a metà: si mostra ma si richiede; completo: si tiene', () async {
    await StorageService.init(
        testPath: Directory.systemTemp.createTempSync('broken_iptv_discover').path);
    String body({required bool complete}) => '{"v":1,"complete":$complete,"sections":'
        '[{"title":"A","items":[{"k":"movie","id":1,"t":"X"}]}]}';
    final adapter = _Adapter();
    final service = DiscoverService(dio: Dio()..httpClientAdapter = adapter);
    Future<int> load() async => (await service.load('https://x/')).length;

    expect(await load(), 0, reason: 'server senza chiave: nessun errore');
    adapter.body = body(complete: false);
    expect(await load(), 1);
    adapter.body = body(complete: true);
    expect(await load(), 1);
    expect(adapter.calls, 3);
    adapter.body = null;
    expect(await load(), 1);
    expect(adapter.calls, 3, reason: 'per 12 ore basta quello salvato');
  });
}
