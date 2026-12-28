import 'dart:convert';

import 'package:dio/dio.dart';

import 'sync_crypto.dart';

/// Il blob che sta sul server e la versione con cui è stato letto.
class SyncSnapshot {
  const SyncSnapshot({required this.blob, required this.etag});

  final Map<String, dynamic> blob;
  final String etag;
}

/// Un altro dispositivo ha scritto fra la nostra lettura e la nostra scrittura:
/// si rilegge, si rifonde e si riprova. Non è un guasto.
class SyncConflictException implements Exception {
  const SyncConflictException();
}

/// Talks to the sync backend (a Cloudflare Worker over D1 — see `sync_worker/`
/// in the repo):
///
/// * `GET <endpoint>/v2/blob/<id>` → the encrypted blob and its version (ETag),
///   404 when this code has never been written;
/// * `PUT <endpoint>/v2/blob/<id>` → replaces it, only if the version is still
///   the one we read.
///
/// There are no accounts: the sync code IS the secret, and it never leaves the
/// device (see [SyncKeys]).
class SyncService {
  SyncService({Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              sendTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 20),
            ));

  final Dio _dio;

  static Uri _uri(String endpoint, String path) =>
      Uri.parse('${endpoint.trim().replaceAll(RegExp(r'/+$'), '')}$path');

  /// The stored blob, or null when this code has nothing yet (first device).
  /// Throws on network/server errors — the caller reports them.
  ///
  /// [known] è la versione già vista: se è ancora quella torna lo stesso `etag`
  /// con un blob vuoto, senza scaricare né decifrare niente.
  Future<SyncSnapshot?> fetch({
    required String endpoint,
    required String code,
    String? known,
  }) async {
    final keys = await deriveSyncKeys(code);
    final resp = await _get(_uri(endpoint, '/v2/blob/${keys.id}'), known: known);
    if (resp.statusCode == 404) return null;
    final etag = resp.headers.value('etag');
    if (known != null && (resp.statusCode == 304 || etag == known)) {
      return SyncSnapshot(blob: const {}, etag: known);
    }
    final body = jsonDecode(resp.data ?? '');
    if (etag == null || body is! Map || body['data'] is! String) {
      throw const FormatException('Risposta del servizio non valida');
    }
    return SyncSnapshot(
      blob: await decryptSyncPayload(body['data'] as String, keys),
      etag: etag,
    );
  }

  /// I dati salvati dalle versioni precedenti, non cifrati. Si legge solo
  /// quando il formato nuovo è ancora vuoto, per portarsi dietro la cronologia.
  Future<Map<String, dynamic>?> fetchLegacy({
    required String endpoint,
    required String code,
  }) async {
    final resp = await _get(_uri(endpoint, '/v1/blob/$code'));
    if (resp.statusCode == 404) return null;
    final body = jsonDecode(resp.data ?? '');
    return body is Map ? body.cast<String, dynamic>() : null;
  }

  Future<Response<String>> _get(Uri uri, {String? known}) => _dio.getUri<String>(
        uri,
        options: Options(
          responseType: ResponseType.plain,
          // 404 is a normal answer ("nothing stored"), not a failure.
          validateStatus: (s) => s == 200 || s == 404 || (s == 304 && known != null),
          headers: {'Cache-Control': 'no-cache', 'If-None-Match': ?known},
        ),
      );

  /// Writes [blob]. [etag] is the version it was merged from, null when there
  /// was nothing. Throws [SyncConflictException] when that is no longer true.
  Future<void> push({
    required String endpoint,
    required String code,
    required Map<String, dynamic> blob,
    required String? etag,
  }) async {
    final keys = await deriveSyncKeys(code);
    final resp = await _dio.putUri<String>(
      _uri(endpoint, '/v2/blob/${keys.id}'),
      data: jsonEncode({'v': 2, 'data': await encryptSyncPayload(blob, keys)}),
      options: Options(
        contentType: Headers.jsonContentType,
        responseType: ResponseType.plain,
        validateStatus: (s) => s == 200 || s == 412,
        headers: etag == null ? const {'If-None-Match': '*'} : {'If-Match': etag},
      ),
    );
    if (resp.statusCode == 412) throw const SyncConflictException();
  }
}
