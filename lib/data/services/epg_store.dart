import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../core/off_thread.dart';
import '../models/epg_program.dart';

/// Parses an XMLTV document (plain or gzipped bytes) into programmes per
/// channel id, keeping only a now−6h … now+36h window (and optionally only
/// [onlyChannels]).
///
/// A pezzi: la guida di un provider può superare i 60 MB, e tenerla tutta
/// aperta come testo in un colpo solo è troppo per la memoria di un Firestick.
Map<String, List<EpgProgram>> parseXmltvBytes(
  List<int> bytes, {
  Set<String>? onlyChannels,
  DateTime? from,
  DateTime? to,
}) {
  if (bytes.isEmpty) return const {};
  final parser = _XmltvParser(onlyChannels: onlyChannels, from: from, to: to);
  final text = const Utf8Decoder(allowMalformed: true).startChunkedConversion(parser);
  // Gunzip if needed (magic bytes 0x1f 0x8b), common for XMLTV feeds.
  final gzipped = bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
  final input = gzipped ? gzip.decoder.startChunkedConversion(text) : text;
  const chunk = 256 * 1024;
  for (var i = 0; i < bytes.length; i += chunk) {
    final end = i + chunk < bytes.length ? i + chunk : bytes.length;
    input.add(bytes is Uint8List ? Uint8List.sublistView(bytes, i, end) : bytes.sublist(i, end));
  }
  input.close();
  return parser.result();
}

Map<String, List<EpgProgram>> parseXmltv(
  String xml, {
  Set<String>? onlyChannels,
  DateTime? from,
  DateTime? to,
}) =>
    (_XmltvParser(onlyChannels: onlyChannels, from: from, to: to)..add(xml)).result();

class _XmltvParser implements Sink<String> {
  _XmltvParser({this.onlyChannels, DateTime? from, DateTime? to})
      : _from = from ?? DateTime.now().subtract(const Duration(hours: 6)),
        _to = to ?? DateTime.now().add(const Duration(hours: 36));

  static final _programme =
      RegExp(r'<programme\b([^>]*)>(.*?)</programme>', dotAll: true);
  static final _title = RegExp(r'<title[^>]*>(.*?)</title>', dotAll: true);
  static final _desc = RegExp(r'<desc[^>]*>(.*?)</desc>', dotAll: true);

  final Set<String>? onlyChannels;
  final DateTime _from;
  final DateTime _to;
  final _byChannel = <String, List<EpgProgram>>{};
  String _rest = '';

  @override
  void add(String piece) {
    final text = _rest + piece;
    var done = 0;
    for (final m in _programme.allMatches(text)) {
      done = m.end;
      _read(m.group(1)!, m.group(2)!);
    }
    _rest = text.substring(done);
    // Fra un programma e l'altro non c'è niente da conservare (l'elenco dei
    // canali in testa può essere lungo MB): basta la coda, dove potrebbe
    // esserci un tag spezzato a metà.
    final open = _rest.indexOf('<programme');
    if (open > 0) {
      _rest = _rest.substring(open);
    } else if (open < 0 && _rest.length > 16) {
      _rest = _rest.substring(_rest.length - 16);
    }
  }

  @override
  void close() {}

  void _read(String attrs, String body) {
    final rawChannel = _attr(attrs, 'channel');
    if (rawChannel == null) return;
    final channel = _unescape(rawChannel);
    if (onlyChannels != null && !onlyChannels!.contains(channel)) return;
    final start = parseXmltvTime(_attr(attrs, 'start'));
    final stop = parseXmltvTime(_attr(attrs, 'stop'));
    if (start == null || stop == null) return;
    if (stop.isBefore(_from) || start.isAfter(_to)) return;
    final title = _unescape(_title.firstMatch(body)?.group(1) ?? '').trim();
    (_byChannel[channel] ??= []).add(EpgProgram(
      title: title.isEmpty ? 'Programma' : title,
      description: _unescape(_desc.firstMatch(body)?.group(1) ?? '').trim(),
      start: start,
      end: stop,
    ));
  }

  Map<String, List<EpgProgram>> result() {
    for (final list in _byChannel.values) {
      list.sort((a, b) => a.start.compareTo(b.start));
    }
    return _byChannel;
  }
}

String? _attr(String attrs, String key) {
  final m = RegExp('\\b$key=(?:"([^"]*)"|\'([^\']*)\')').firstMatch(attrs);
  return m?.group(1) ?? m?.group(2);
}

/// Parses an XMLTV timestamp like `20240101203000 +0100`.
DateTime? parseXmltvTime(String? s) {
  if (s == null || s.length < 14) return null;
  try {
    final y = int.parse(s.substring(0, 4));
    final mo = int.parse(s.substring(4, 6));
    final d = int.parse(s.substring(6, 8));
    final h = int.parse(s.substring(8, 10));
    final mi = int.parse(s.substring(10, 12));
    final se = int.parse(s.substring(12, 14));
    var dt = DateTime.utc(y, mo, d, h, mi, se);
    final tz = RegExp(r'([+-])(\d{2})(\d{2})').firstMatch(s);
    if (tz != null) {
      final sign = tz.group(1) == '-' ? 1 : -1; // convert to UTC
      final offH = int.parse(tz.group(2)!);
      final offM = int.parse(tz.group(3)!);
      dt = dt.add(Duration(hours: sign * offH, minutes: sign * offM));
    }
    return dt.toLocal();
  } catch (_) {
    return null;
  }
}

final _entity = RegExp(r'&(?:#(\d+)|#[xX]([0-9a-fA-F]+)|(amp|lt|gt|quot|apos));');

/// In una passata sola: a catena, `&amp;lt;` diventerebbe `<`.
String _unescape(String s) => s
    .replaceAll('<![CDATA[', '')
    .replaceAll(']]>', '')
    .replaceAllMapped(_entity, (m) {
      final code = m[1] != null
          ? int.tryParse(m[1]!)
          : m[2] != null
              ? int.tryParse(m[2]!, radix: 16)
              : null;
      if (code != null) {
        return code <= 0x10FFFF ? String.fromCharCode(code) : m[0]!;
      }
      return switch (m[3]) {
        'amp' => '&',
        'lt' => '<',
        'gt' => '>',
        'quot' => '"',
        'apos' => "'",
        _ => m[0]!,
      };
    });

/// Bulk EPG for an Xtream profile: downloads the panel's whole guide ONCE
/// (`xmltv.php`) and answers every channel lookup locally — the way
/// mainstream IPTV apps (TiviMate & co.) do it. One request instead of one
/// per visible channel tile, which panels read as flooding.
///
/// The raw guide is also cached on a file for [ttl], so app relaunches don't
/// re-download it. When the guide is unavailable or lacks a channel, callers
/// fall back to the per-channel short-EPG (throttled + cached).
class EpgStore {
  EpgStore({
    required this._fetch, // exposed to callers as `fetch:`
    this._cacheFile, // exposed to callers as `cacheFile:`
    this.ttl = const Duration(hours: 12),
  });

  final Future<List<int>?> Function() _fetch;
  final File? _cacheFile;
  final Duration ttl;

  /// Dopo un fallimento si riprova, ma non a ogni riquadro che si disegna.
  static const _retryAfter = Duration(minutes: 10);

  Future<bool>? _loading;
  DateTime? _reloadAt;
  Map<String, List<EpgProgram>>? _byChannel;

  /// Loads the guide (single-flight). False = bulk EPG unavailable.
  ///
  /// Scade come il file: un'app lasciata accesa sulla TV per giorni altrimenti
  /// arriverebbe in fondo alla guida scaricata all'avvio e non mostrerebbe più
  /// niente.
  Future<bool> ensureLoaded() {
    final reloadAt = _reloadAt;
    if (_loading != null && reloadAt != null && DateTime.now().isAfter(reloadAt)) {
      _loading = null;
    }
    return _loading ??= _load().then((ok) {
      _reloadAt = DateTime.now().add(ok ? ttl : _retryAfter);
      return ok || _byChannel != null;
    });
  }

  static Future<Map<String, List<EpgProgram>>> _parse(List<int> bytes) =>
      offThread(bytes.length, () => parseXmltvBytes(bytes));

  Future<bool> _load() async {
    _reloadAt = null;
    // 1. Fresh file cache.
    try {
      final f = _cacheFile;
      if (f != null && await f.exists()) {
        final age = DateTime.now().difference(await f.lastModified());
        if (age < ttl) {
          final parsed = await _parse(await f.readAsBytes());
          if (parsed.isNotEmpty) {
            _byChannel = parsed;
            return true;
          }
        }
      }
    } catch (_) {}

    // 2. Network (one request for the whole guide).
    try {
      final bytes = await _fetch();
      if (bytes == null || bytes.isEmpty) return false;
      final parsed = await _parse(bytes);
      if (parsed.isEmpty) return false;
      _byChannel = parsed;
      try {
        await _cacheFile?.writeAsBytes(bytes, flush: true);
      } catch (_) {}
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Current + upcoming programmes for [epgChannelId], or null when the bulk
  /// guide has nothing for that channel (caller decides whether to fall back).
  List<EpgProgram>? programsFor(String epgChannelId, {int limit = 20}) {
    final all = _byChannel?[epgChannelId];
    if (all == null || all.isEmpty) return null;
    final now = DateTime.now();
    final upcoming = all.where((p) => p.end.isAfter(now)).take(limit).toList();
    return upcoming.isNotEmpty ? upcoming : null;
  }
}
