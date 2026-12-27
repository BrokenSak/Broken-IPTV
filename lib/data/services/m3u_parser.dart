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
final _cross = RegExp(r'^(.*?)[\s._\-|]*\b(\d{1,2})x(\d{1,3})\b(.*)$');
final _vodFile = RegExp(r'\.(mp4|mkv|avi|m4v|mov|flv)$');
final _attribute = RegExp(r'([a-zA-Z0-9-]+)="([^"]*)"');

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

  String? info;
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.startsWith('#EXTINF')) {
      info = line;
      continue;
    }
    if (line.isEmpty || line.startsWith('#') || info == null) continue;

    final attrs = {for (final m in _attribute.allMatches(info)) m[1]!: m[2]!.trim()};
    final name = _displayName(info);
    info = null;
    String? attr(String key) => attrs[key]?.isNotEmpty == true ? attrs[key] : null;
    final group = attr('group-title') ?? 'Senza categoria';
    final logo = attr('tvg-logo');

    if (!_isVod(line)) {
      final tvgId = attr('tvg-id');
      final id = unique(tvgId ?? 'm3u_ch_${stableHash(name)}');
      out.urls[id] = line;
      out.channels.add(Channel(
        streamId: id,
        name: name,
        categoryId: group,
        logoUrl: logo,
        epgChannelId: tvgId,
      ));
      continue;
    }

    final episode = _season.firstMatch(name) ?? _cross.firstMatch(name);
    final show = episode?.group(1)!.trim() ?? '';
    if (episode != null && show.isNotEmpty) {
      final seriesId = 'm3u_ser_${stableHash(show.toLowerCase())}';
      final season = int.parse(episode[2]!);
      final number = int.parse(episode[3]!);
      final id = unique('m3u_ep_${stableHash('${show.toLowerCase()}|$season|$number')}');
      out.urls[id] = line;
      final detail = out.series.putIfAbsent(seriesId, () {
        out.seriesItems.add(SeriesItem(
            seriesId: seriesId, name: show, categoryId: group, coverUrl: logo));
        return SeriesDetail(
            seriesId: seriesId, name: show, coverUrl: logo, episodesBySeason: {});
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
    out.urls[id] = line;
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
      _vodFile.hasMatch(lower.split('?').first);
}

String extensionOfUrl(String url) {
  final m = RegExp(r'\.([a-zA-Z0-9]{2,4})$').firstMatch(url.split('?').first);
  return m?.group(1) ?? 'mp4';
}

/// Chiave di cache di una playlist: l'indirizzo ha dentro le credenziali.
String m3uCacheKey(String url) => 'm3u|${stableHash(url)}';
