import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/presentation/screens/player/series_prompts.dart';

/// Rules for the floating "Prossimo episodio" and "Salta sigla" shortcuts.
void main() {
  const episode = Duration(minutes: 42);

  bool nextAt(
    Duration position, {
    bool isSeries = true,
    bool isLive = false,
    bool hasNext = true,
    Duration duration = episode,
    Duration? credits,
  }) {
    return shouldShowNextEpisode(
      isSeries: isSeries,
      isLive: isLive,
      hasNextEpisode: hasNext,
      position: position,
      duration: duration,
      credits: credits,
    );
  }

  test('shows over the end credits', () {
    expect(nextAt(episode - const Duration(seconds: 30)), isTrue);
    expect(nextAt(episode), isTrue);
  });

  test('stays hidden before the credits window', () {
    expect(nextAt(episode - const Duration(minutes: 5)), isFalse);
    expect(nextAt(episode - const Duration(seconds: 46)), isFalse);
    expect(nextAt(episode - const Duration(seconds: 45)), isTrue);
  });

  test('with the real credits time, from there on and not before', () {
    const early = Duration(minutes: 38), late = Duration(minutes: 41, seconds: 40);
    expect(nextAt(early, credits: early), isTrue);
    expect(nextAt(early - const Duration(seconds: 1), credits: early), isFalse);
    expect(nextAt(late - const Duration(seconds: 1), credits: late), isFalse);
    expect(nextAt(episode, credits: late), isTrue);
    expect(nextAt(early, credits: early, hasNext: false), isFalse);
  });

  test('salta sigla: solo dentro la sigla, e solo se si sa dov\'è', () {
    const intro = (start: Duration(seconds: 60), end: Duration(seconds: 100));
    bool at(int seconds) =>
        shouldShowSkipIntro(intro: intro, position: Duration(seconds: seconds));
    expect([59, 60, 97, 98, 100].map(at), [false, true, true, false, false]);
    expect(shouldShowSkipIntro(intro: null, position: const Duration(seconds: 70)), isFalse);
  });

  test('needs a next episode to exist', () {
    expect(nextAt(episode - const Duration(seconds: 30), hasNext: false), isFalse);
  });

  test('not offered on clips shorter than the credits window', () {
    // "The last 45 seconds" of a 1-minute clip is most of it.
    expect(nextAt(const Duration(seconds: 50), duration: const Duration(minutes: 1)), isFalse);
  });

  test('never for movies, live, or an unknown duration', () {
    expect(nextAt(episode - const Duration(seconds: 30), isSeries: false), isFalse);
    expect(nextAt(const Duration(seconds: 10), isLive: true), isFalse);
    expect(nextAt(const Duration(seconds: 10), duration: Duration.zero), isFalse);
  });
}
