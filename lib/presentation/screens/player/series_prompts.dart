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

/// Se proporre «Salta sigla».
///
/// ⚠️ Solo coi tempi veri di quella puntata. I pannelli non li danno, e tirare a
/// indovinare (un tempo fisso, il punto della puntata prima) finiva sempre nel
/// posto sbagliato: per questo il pulsante era stato tolto.
bool shouldShowSkipIntro({
  required ({Duration start, Duration end})? intro,
  required Duration position,
}) =>
    // Negli ultimi due secondi non c'è più niente da saltare.
    intro != null &&
    position >= intro.start &&
    position < intro.end - const Duration(seconds: 2);
