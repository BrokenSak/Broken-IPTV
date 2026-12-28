import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/models/watch_progress.dart';
import '../data/services/content_source.dart';
import 'live_providers.dart';
import 'series_providers.dart';
import 'watch_progress_providers.dart';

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

/// L'episodio da aprire dopo [p], finito di guardare. Se era l'ultimo, o la
/// playlist non risponde in fretta, resta [p].
Future<WatchProgress> _nextUp(WidgetRef ref, WatchProgress p) async {
  try {
    final detail = await ref
        .read(seriesDetailProvider(p.seriesId!).future)
        .timeout(const Duration(seconds: 5));
    final next = detail.after(p.episodeId);
    if (next == null) return p;
    final seen =
        ref.read(watchProgressProvider.notifier).forEpisode(p.seriesId!, next.id);
    return WatchProgress.fromMap({
      ...p.toMap(),
      'episodeId': next.id,
      'episodeLabel': '${next.episodeNum}. ${next.title}',
      'url': '${next.id}.${next.containerExtension}',
      'positionMs': seen?.positionMs ?? 0,
      'durationMs': seen?.durationMs ?? 0,
    });
  } catch (_) {
    return p;
  }
}

bool _opening = false;

/// Riapre un titolo di "Continua a guardare" dal punto giusto.
Future<void> openResume(BuildContext context, WidgetRef ref, WatchProgress p) async {
  if (_opening) return; // Un secondo OK mentre il pannello risponde.
  _opening = true;
  ContentSource? source;
  try {
    source = await ref.read(xtreamSessionProvider.future);
    if (context.mounted && p.kind == WatchKind.series && p.finished) {
      p = await _nextUp(ref, p);
    }
  } catch (_) {
    // Playlist irraggiungibile: si prova con l'indirizzo salvato.
  } finally {
    _opening = false;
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
