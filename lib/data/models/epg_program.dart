import 'dart:convert';

class EpgProgram {
  const EpgProgram({
    required this.title,
    required this.start,
    required this.end,
  });

  final String title;
  final DateTime start;
  final DateTime end;

  static const _placeholderPhrases = [
    'epg non disponibile',
    'epg not available',
    'no epg',
    'not available',
    'non disponibile',
    'no information',
    'nessuna informazione',
    'no data',
  ];

  /// True for the fake filler entries some panels emit for channels without a
  /// real guide ("EPG NON DISPONIBILE" & co., or entries with no/zero-length
  /// time span — the parser falls back to `now` for missing timestamps, which
  /// is where the "random time with a bar" came from). The UI must treat these
  /// as "no EPG at all" and show nothing.
  bool get isPlaceholder {
    if (!end.isAfter(start)) return true;
    final t = title.trim().toLowerCase();
    if (t.isEmpty) return true;
    return _placeholderPhrases.any(t.contains);
  }

  static String _decodeBase64(dynamic v) {
    if (v == null) return '';
    var s = v.toString();
    if (s.isEmpty) return '';
    final padded = s.padRight((s.length + 3) ~/ 4 * 4, '=');
    try {
      return utf8.decode(base64.decode(padded));
    } catch (_) {
      return s;
    }
  }

  static int? _asInt(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString());
  }

  factory EpgProgram.fromJson(Map<String, dynamic> json) {
    final startTs = _asInt(json['start_timestamp']);
    final endTs = _asInt(json['stop_timestamp']);
    return EpgProgram(
      title: _decodeBase64(json['title']),
      start: startTs != null
          ? DateTime.fromMillisecondsSinceEpoch(startTs * 1000)
          : DateTime.now(),
      end: endTs != null
          ? DateTime.fromMillisecondsSinceEpoch(endTs * 1000)
          : DateTime.now(),
    );
  }
}

/// Il ritardo più lungo che si riconosce ("+18" è un'altra cosa), e quindi
/// quanto passato tiene la guida.
const kMaxTimeshiftHours = 6;

/// Quante ore è in ritardo un canale "+1", dal suo nome.
///
/// Il più staccato dal numero vale solo se è staccato anche dal nome: "Rai 1 + 1"
/// sì, "Discovery+ 4K" no.
int timeshiftHours(String channelName) {
  final m = RegExp(r'(?:\+|\s\+\s)(\d{1,2})h?\b', caseSensitive: false)
      .firstMatch(channelName);
  final hours = int.tryParse(m?[1] ?? '') ?? 0;
  return hours <= kMaxTimeshiftHours ? hours : 0;
}

/// Il programma in onda adesso su [channelName], con gli orari di quel canale:
/// un "+1" trasmette quello che la guida dà un'ora fa. Null se non c'è;
/// con [orNext] vale il prossimo, mai uno già finito.
EpgProgram? programNow(List<EpgProgram> epg, String channelName, {bool orNext = false}) {
  final late = Duration(hours: timeshiftHours(channelName));
  final at = DateTime.now().subtract(late);
  EpgProgram? found;
  for (final p in epg) {
    if (!p.end.isAfter(at)) continue;
    if (p.start.isAfter(at) && !orNext) break;
    found = p;
    break;
  }
  if (found == null || late == Duration.zero) return found;
  return EpgProgram(
      title: found.title, start: found.start.add(late), end: found.end.add(late));
}
