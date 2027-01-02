/// Quanto prima della fine si propone la puntata dopo, quando non si sa dove
/// cominciano i titoli di coda.
///
/// Misurati su 82 serie: in una puntata su due durano meno di 72 secondi, in una
/// su quattro meno di 42. Coi 90 di prima il pulsante copriva spesso la scena
/// finale; un po' tardi invece non disturba nessuno.
const kCreditsWindow = Duration(seconds: 45);

/// Whether to float the "Prossimo episodio" shortcut over an episode.
///
/// Pure (and so testable) because it is all edge cases: live streams, an
/// unknown duration (the panel hasn't reported it yet), an episode shorter
/// than the credits window, the very first instant of playback.
///
/// [credits] è dove cominciano davvero i titoli di coda, quando si sa (vedi
/// `SkipTimes`); altrimenti valgono gli ultimi [creditsWindow].
bool shouldShowNextEpisode({
  required bool isSeries,
  required bool isLive,
  required bool hasNextEpisode,
  required Duration position,
  required Duration duration,
  Duration? credits,
  Duration creditsWindow = kCreditsWindow,
}) {
  if (!isSeries || isLive || !hasNextEpisode) return false;
  // No duration yet = nothing is known about where we are.
  if (duration <= Duration.zero) return false;
  // The duration guard keeps the prompt off clips shorter than the window,
  // where "the last 45 seconds" would be most of the episode.
  if (duration <= const Duration(minutes: 2)) return false;
  if (position <= Duration.zero) return false;
  return position >= (credits ?? duration - creditsWindow);
}

/// Cosa si può saltare adesso, il riassunto o la sigla, e dove si arriva.
///
/// Uno alla volta: di solito vengono uno dopo l'altra, ma nell'archivio a volte si
/// accavallano, e lì vale il riassunto.
///
/// ⚠️ Solo coi tempi veri di quella puntata. I pannelli non li danno, e tirare a
/// indovinare (un tempo fisso, il punto della puntata prima) finiva sempre nel
/// posto sbagliato: per questo il pulsante era stato tolto.
({String label, Duration to})? skippableAt(
  Duration position, {
  required ({Duration start, Duration end})? recap,
  required ({Duration start, Duration end})? intro,
}) {
  for (final (label, segment) in [('Salta riassunto', recap), ('Salta sigla', intro)]) {
    // Negli ultimi due secondi non c'è più niente da saltare.
    if (segment != null &&
        position >= segment.start &&
        position < segment.end - const Duration(seconds: 2)) {
      return (label: label, to: segment.end);
    }
  }
  return null;
}
