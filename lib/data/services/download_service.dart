import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import 'dio_error_utils.dart';
import 'm3u_parser.dart' show splitStreamUrl;
import 'panel_http.dart';

/// Il pannello ha risposto «tutto bene», ma con una paginetta al posto del video.
class NotAVideoException implements Exception {
  const NotAVideoException();
}

/// Perché uno scaricamento non è riuscito. [stop] = i prossimi in coda
/// farebbero la stessa fine.
typedef DownloadFailure = ({String text, bool stop});

DownloadFailure downloadFailure(Object error) {
  if (isDiskFull(error)) return (text: diskFullText, stop: true);
  final status = error is DioException ? error.response?.statusCode : null;
  if (status == 404 || status == 410) {
    return (text: 'Il server non ha più questo video.', stop: false);
  }
  if (status != null || error is NotAVideoException) {
    return (
      text: 'Il server ha rifiutato: forse la playlist è in uso su un altro '
          'dispositivo. Riprova più tardi.',
      stop: true,
    );
  }
  return (text: 'Interrotto: controlla la connessione e riprova.', stop: true);
}

/// Low-level file downloader: fetches a panel URL to a local file, reporting
/// progress and honouring cancellation. The queue/orchestration lives in the
/// DownloadsNotifier; this class only does one transfer at a time on request.
class DownloadService {
  /// `<app-support>/downloads`, created on first use.
  Future<Directory> downloadsDir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}downloads');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Absolute path for a download, derived from its key + container extension.
  Future<String> filePathFor(String key, String ext) async {
    final dir = await downloadsDir();
    final safe = key.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return '${dir.path}${Platform.pathSeparator}$safe.$ext';
  }

  /// Downloads [url] to [savePath]. Partial files are removed on error so a
  /// retry always starts clean. [receiveTimeout] here is the inactivity gap
  /// between chunks (dio 5), not a total cap — sized large for slow panels.
  ///
  /// ⚠️ [url] può portarsi dietro le intestazioni della lista M3U.
  Future<void> download({
    required String url,
    required String savePath,
    required CancelToken cancelToken,
    required void Function(int received, int total) onProgress,
  }) async {
    final (address, headers) = splitStreamUrl(url);
    final response = await createPanelDio(receiveTimeout: const Duration(minutes: 2)).download(
      address,
      savePath,
      cancelToken: cancelToken,
      deleteOnError: true,
      onReceiveProgress: onProgress,
      options: Options(headers: headers),
    );
    final file = File(savePath);
    final size = await file.length();
    final type = response.headers.value(Headers.contentTypeHeader) ?? '';
    if (size == 0 || size < 64 * 1024 && type.startsWith('text/')) {
      await file.delete();
      throw const NotAVideoException();
    }
  }

  Future<void> deleteFile(String? path) async {
    if (path == null) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {
      // Best-effort: a missing/locked file must not break removal from the UI.
    }
  }

  Future<bool> fileExists(String? path) async {
    if (path == null) return false;
    try {
      return File(path).exists();
    } catch (_) {
      return false;
    }
  }
}
