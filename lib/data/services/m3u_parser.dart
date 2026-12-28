import 'dart:convert';

import '../../core/stable_hash.dart';
import '../models/channel.dart';
import '../models/series_item.dart';
import '../models/vod_item.dart';

/// Una playlist M3U già divisa in canali, film e serie. Solo dati semplici: si
/// costruisce in un isolate.
class M3uPlaylist {
  final channels = <Channel>[];
  final movies = <VodItem>[];
  final series = <String, SeriesDetail>{};
  final seriesItems = <SeriesItem>[];

  /// id di canale, film o episodio → indirizzo.
  final urls = <String, String>{};
}

final _season = RegExp(r'^(.*?)[\s._\-|]*\bS(\d{1,2})[\s._\-]*E(\d{1,4})\b(.*)$', caseSensitive: false);
// "4x4" sono le ruote, non la stagione 4.
final _cross = RegExp(r'^(.*?)[\s._\-|]*\b(?!4x4\b)(\d{1,2})x(\d{1,3})\b(.*)$');
final _vodFile = RegExp(r'\.(mp4|mkv|avi|m4v|mov|flv)$');
final _attribute = RegExp(r'([a-zA-Z0-9-]+)="([^"]*)"');
final _vlcOption = RegExp(r'^#EXTVLCOPT:http-(user-agent|referrer)=(.+)$', caseSensitive: false);

/// Riempitivi di chi genera le liste: non sono il canale di nessuna guida.
const _noGuide = {'none', 'null', 'undefined', 'n/a', '0', '-', '.', 'no_id', 'unknown'};

/// Un indirizzo in stile Kodi, `http://…|User-Agent=…&Referer=…`: l'indirizzo e
/// le intestazioni da mandare. Senza, chi le pretende non risponde.
(String, Map<String, String>) splitStreamUrl(String url) {
  final [address, ...rest] = url.split('|');
  try {
    return (address, Uri.splitQueryString(rest.join('|')));
  } catch (_) {
    return (address, const {}); // Un "%" lasciato a metà.
  }
}

/// [parseM3u] dai byte. Lancia se non è una playlist: una pagina d'errore non
/// deve prendere il posto della lista buona.
M3uPlaylist parseM3uBytes(List<int> bytes) {
  var text = utf8.decode(bytes, allowMalformed: true);
  if (text.contains('\uFFFD')) {
    // Le liste vecchie sono in Latin-1: lì ogni accento è un carattere rotto,
    // mentre in UTF-8 lo è al massimo qualcuno.
    var broken = 0, good = 0;
    for (final c in text.codeUnits) {
      if (c == 0xFFFD) broken++;
      if (c > 0x7F && c != 0xFFFD) good++;
    }
    if (broken > good) text = latin1.decode(bytes);
  }
  if (!text.contains('#EXTINF')) {
    throw Exception('Il link non contiene una playlist M3U.');
  }
  return parseM3u(text);
}

/// Legge una playlist M3U.
///
/// ⚠️ Gli id finiscono in preferiti, progressi e sincronizzazione: devono
/// restare gli stessi quando il provider aggiunge o sposta righe. Per questo
/// vengono dal **nome** e non dalla posizione — con la posizione, un film nuovo
/// in cima alla lista spostava ogni preferito sul titolo accanto. E due canali
/// con lo stesso `tvg-id` (HD e 4K) hanno id diversi, se no parte sempre
/// l'ultimo.
M3uPlaylist parseM3u(String text) {
  final out = M3uPlaylist();
  final seen = <String, int>{};
  String unique(String base) {
    final n = seen.update(base, (n) => n + 1, ifAbsent: () => 1);
    return n == 1 ? base : '$base.$n';
  }

  // La prima categoria di ogni serie: la stessa in un'altra (di solito un'altra
  // lingua o qualità) è una serie a sé, se no ogni episodio compare due volte.
  final firstGroup = <String, String>{};
  final headers = <String>[];
  String? info;
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.startsWith('#EXTINF')) {
      info = line;
      headers.clear();
      continue;
    }
    final option = _vlcOption.firstMatch(line);
    if (option != null) {
      final name = option[1]!.toLowerCase() == 'referrer' ? 'Referer' : 'User-Agent';
      headers.add('$name=${Uri.encodeQueryComponent(option[2]!)}');
    }
    if (line.isEmpty || line.startsWith('#') || info == null) continue;

    final written = {for (final m in _attribute.allMatches(info)) m[1]!: m[2]!.trim()};
    final attrs = {for (final e in written.entries) e.key.toLowerCase(): e.value};
    final name = _displayName(info);
    info = null;
    String? attr(String key) => attrs[key]?.isNotEmpty == true ? attrs[key] : null;
    final url = headers.isEmpty || line.contains('|') ? line : '$line|${headers.join('&')}';
    final group = attr('group-title') ?? 'Senza categoria';
    final logo = attr('tvg-logo');

    if (!_isVod(line)) {
      // ⚠️ Per l'id conta solo `tvg-id` scritto così, riempitivi compresi: è come
      // sono stati salvati i preferiti.
      final tvgId = written['tvg-id'] ?? '';
      final id = unique(tvgId.isNotEmpty ? tvgId : 'm3u_ch_${stableHash(name)}');
      final guide = attr('tvg-id');
      out.urls[id] = url;
      out.channels.add(Channel(
        streamId: id,
        name: name,
        categoryId: group,
        logoUrl: logo,
        epgChannelId: _noGuide.contains(guide?.toLowerCase()) ? null : guide,
      ));
      continue;
    }

    final episode = _season.firstMatch(name) ?? _cross.firstMatch(name);
    final show = episode?.group(1)!.trim() ?? '';
    if (episode != null && show.isNotEmpty) {
      final key = show.toLowerCase();
      final first = firstGroup.putIfAbsent(key, () => group);
      final seriesId = 'm3u_ser_${stableHash(first == group ? key : '$key|$group')}';
      final season = int.parse(episode[2]!);
      final number = int.parse(episode[3]!);
      final id = unique('m3u_ep_${stableHash('$key|$season|$number')}');
      out.urls[id] = url;
      final detail = out.series.putIfAbsent(seriesId, () {
        out.seriesItems.add(SeriesItem(
            seriesId: seriesId, name: show, categoryId: group, coverUrl: logo));
        return SeriesDetail(
            seriesId: seriesId,
            name: show,
            categoryId: group,
            coverUrl: logo,
            episodesBySeason: {});
      });
      final title = episode[4]!.replaceFirst(RegExp(r'^[\s._\-|:]+'), '').trim();
      (detail.episodesBySeason[season] ??= []).add(Episode(
        id: id,
        title: title.isEmpty ? 'Episodio $number' : title,
        episodeNum: number,
        season: season,
        containerExtension: extensionOfUrl(line),
        imageUrl: logo,
      ));
      continue;
    }

    final id = unique('m3u_vod_${stableHash(name.toLowerCase())}');
    out.urls[id] = url;
    out.movies.add(VodItem(
      streamId: id,
      name: name,
      categoryId: group,
      posterUrl: logo,
      containerExtension: extensionOfUrl(line),
    ));
  }
  for (final detail in out.series.values) {
    for (final episodes in detail.episodesBySeason.values) {
      episodes.sort((a, b) => a.episodeNum.compareTo(b.episodeNum));
    }
  }
  return out;
}

/// Tutto ciò che segue la virgola che chiude gli attributi: il nome può
/// contenerne altre ("Io, robot").
String _displayName(String info) {
  final attrs = _attribute.allMatches(info);
  final comma = info.indexOf(',', attrs.isEmpty ? 0 : attrs.last.end);
  final name = comma >= 0 ? info.substring(comma + 1).trim() : '';
  return name.isEmpty ? 'Senza nome' : name;
}

bool _isVod(String url) {
  final lower = url.toLowerCase();
  return lower.contains('/movie/') ||
      lower.contains('/series/') ||
      _vodFile.hasMatch(lower.split(_afterFile).first);
}

String extensionOfUrl(String url) {
  final m = RegExp(r'\.([a-zA-Z0-9]{2,4})$').firstMatch(url.split(_afterFile).first);
  return m?.group(1) ?? 'mp4';
}

/// Dove finisce il nome del file: parametri, o intestazioni ([splitStreamUrl]).
final _afterFile = RegExp(r'[?|]');
