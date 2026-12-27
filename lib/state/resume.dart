import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/models/watch_progress.dart';
import '../data/services/content_source.dart';
import 'live_providers.dart';

/// L'indirizzo **di adesso** per un film o un episodio salvato.
///
/// ⚠️ Quello memorizzato contiene server, utente e password di quando l'hai
/// guardato: dopo una modifica alla playlist non risponde più. Dell'indirizzo
/// vecchio si tiene solo l'estensione; [stored] resta per i titoli che la
/// playlist non ha più.
String currentStreamUrl(
  ContentSource? source, {
  required String stored,
  String? vodId,
  String? episodeId,
}) {
  if (source == null) return stored;
  final file = Uri.tryParse(stored)?.pathSegments.lastOrNull ?? '';
  final dot = file.lastIndexOf('.');
  final ext = dot > 0 ? file.substring(dot + 1) : 'mp4';
  final url = vodId != null
      ? source.vodStreamUrl(vodId, ext)
      : episodeId != null
          ? source.seriesEpisodeUrl(episodeId, ext)
          : '';
  return url.isEmpty ? stored : url;
}

/// Riapre un titolo di "Continua a guardare" dal punto giusto.
Future<void> openResume(BuildContext context, WidgetRef ref, WatchProgress p) async {
  ContentSource? source;
  try {
    source = await ref.read(xtreamSessionProvider.future);
  } catch (_) {
    // Playlist irraggiungibile: si prova con l'indirizzo salvato.
  }
  if (!context.mounted) return;
  final series = p.kind == WatchKind.series;
  context.push(
    Uri(path: '/player', queryParameters: {
      'url': currentStreamUrl(source,
          stored: p.url, vodId: p.vodId, episodeId: p.episodeId),
      'name': series ? (p.episodeLabel ?? p.name) : p.name,
      if (series) ...{
        'seriesId': p.seriesId!,
        'episodeId': p.episodeId!,
        'epLabel': p.episodeLabel ?? '',
      } else
        'vodId': p.vodId!,
      if (p.imageUrl != null) 'poster': p.imageUrl!,
      // Only a genuinely resumable point: a finished episode's position would
      // ask the player to seek past the end.
      if (p.resumable) 'resume': '${p.positionMs}',
    }).toString(),
  );
}
