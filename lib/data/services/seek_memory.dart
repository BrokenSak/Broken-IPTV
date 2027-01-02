import 'dart:convert';

import 'storage_service.dart';

/// I server su cui uno spostamento va fatto riaprendo il video.
///
/// ⚠️ Spostandosi, il motore apre il collegamento nuovo **prima** di chiudere il
/// vecchio. Un pannello che ne concede uno solo lo rifiuta, e il vecchio resta
/// lì: la rotella girava finché non si usciva e si rientrava. Chi l'ha fatto una
/// volta lo rifà, quindi lo si ricorda per qualche giorno.
abstract final class SeekMemory {
  static const _key = 'seek_by_reopening';
  static const _valid = Duration(days: 7);

  static Map<Object?, Object?> get _hosts => switch (StorageService.prefsBox.get(_key)) {
        final Map<Object?, Object?> m => m,
        _ => const {},
      };

  static String? _host(String url) {
    // Nelle playlist M3U dopo la barra ci sono le intestazioni.
    final host = Uri.tryParse(url.split('|').first)?.host ?? '';
    return host.isEmpty ? null : host;
  }

  static bool mustReopen(String url) => switch (_hosts[_host(url)]) {
        final int at => DateTime.now().millisecondsSinceEpoch - at < _valid.inMilliseconds,
        _ => false,
      };

  static void refused(String url) {
    final host = _host(url);
    if (host == null) return;
    StorageService.prefsBox
        .put(_key, {..._hosts, host: DateTime.now().millisecondsSinceEpoch});
  }
}

/// Se [to] è già nella memoria del motore: lì ci si sposta senza rete. [state] è
/// la sua proprietà `demuxer-cache-state`.
bool isCached(String state, Duration to) {
  final Object? json;
  try {
    json = jsonDecode(state);
  } on FormatException {
    return false;
  }
  if (json is! Map) return false;
  final ranges = json['seekable-ranges'];
  if (ranges is! List) return false;
  final at = to.inMilliseconds / 1000;
  return ranges.any((r) => switch (r) {
        // Un po' prima della fine: proprio in fondo i dati stanno arrivando.
        {'start': final num start, 'end': final num end} => at >= start && at <= end - 1,
        _ => false,
      });
}
