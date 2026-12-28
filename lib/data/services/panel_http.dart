import 'dart:convert';

import 'package:dio/dio.dart';

import '../../core/off_thread.dart';

export '../models/json_utils.dart' show asPanelList;

/// User-Agent sent to panels for API/playlist calls. Many Xtream panels
/// filter out unknown agents (Dart's default is "Dart/x.x (dart:io)") while
/// accepting the ones mainstream IPTV players send; okhttp is the HTTP stack
/// used by most Android IPTV apps, so it is the most widely accepted. This is
/// why a panel could answer the login handshake (expiry) but refuse the
/// catalog actions.
const String kPanelUserAgent = 'okhttp/4.12.0';

/// Un indirizzo scritto a mano, spesso senza `http://` davanti.
String withScheme(String url) {
  final u = url.trim();
  return u.contains('://') ? u : 'http://$u';
}

/// Dio client for panel calls: player-friendly User-Agent and timeouts sized
/// for big catalogs on slow panels (Cloudflare-fronted ones have been seen
/// taking 45s+ to first byte — the receive timeout must sit above that, and
/// the disk cache makes the wait a one-off).
Dio createPanelDio({
  Duration connectTimeout = const Duration(seconds: 12),
  Duration receiveTimeout = const Duration(seconds: 75),
}) {
  return Dio(BaseOptions(
    connectTimeout: connectTimeout,
    receiveTimeout: receiveTimeout,
    headers: const {'User-Agent': kPanelUserAgent},
  ));
}

/// Decodes a panel response to JSON regardless of Content-Type or noise.
///
/// Real-world panels return JSON with a text/html Content-Type, with a UTF-8
/// BOM, or with PHP warnings/HTML printed *before* the JSON payload — often
/// only on the catalog actions, which is how a panel can report the expiry
/// fine and still fail on categories. Returns null when no JSON can be
/// extracted at all.
dynamic decodePanelJson(dynamic data) {
  if (data == null) return null;
  if (data is! String) return data; // already decoded by Dio
  var text = data.trim();
  if (text.isNotEmpty && text.codeUnitAt(0) == 0xFEFF) {
    text = text.substring(1).trim();
  }
  if (text.isEmpty) return null;
  try {
    return jsonDecode(text);
  } catch (_) {
    // Fall through and try to extract the JSON payload buried in the noise.
  }
  // A list of objects ("[{"), then an object ("{"), then any list ("[", e.g.
  // an empty catalog "[]"): try the most specific shape first so a stray "["
  // inside a PHP warning doesn't shadow the real payload.
  for (final (open, close) in const [('[{', ']'), ('{', '}'), ('[', ']')]) {
    final start = text.indexOf(open);
    final end = text.lastIndexOf(close);
    if (start < 0 || end <= start) continue;
    try {
      return jsonDecode(text.substring(start, end + 1));
    } catch (_) {}
  }
  return null;
}

/// [decodePanelJson] dai byte, come li danno la rete e il disco. Di solito va
/// diritto dai byte ai dati: un testo di decine di MB in mezzo è memoria che un
/// Fire Stick non ha.
dynamic decodePanelBytes(List<int> bytes) {
  const utf8 = Utf8Decoder(allowMalformed: true);
  try {
    return utf8.fuse(const JsonDecoder()).convert(bytes);
  } catch (_) {
    return decodePanelJson(utf8.convert(bytes));
  }
}

/// Elabora [bytes] senza fermare l'interfaccia. ⚠️ [parse] può finire in un
/// isolate: deve catturare solo dati semplici, mai una sessione.
Future<T> parseOffThread<T>(List<int> bytes, T Function(List<int>) parse) =>
    offThread(bytes.length, () => parse(bytes));

