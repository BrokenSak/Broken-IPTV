import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/presentation/screens/player/series_prompts.dart';

/// Rules for the floating "Prossimo episodio", "Salta riassunto" and "Salta sigla"
/// shortcuts.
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

  group('salta riassunto e salta sigla', () {
    ({Duration start, Duration end}) from(int start, int end) =>
        (start: Duration(seconds: start), end: Duration(seconds: end));
    (String, int)? at(int seconds,
        {({Duration start, Duration end})? recap, ({Duration start, Duration end})? intro}) {
      final skip = skippableAt(Duration(seconds: seconds), recap: recap, intro: intro);
      return skip == null ? null : (skip.label, skip.to.inSeconds);
    }

    test('solo lì dentro, e solo se si sa dove sono', () {
      const sigla = ('Salta sigla', 100), riassunto = ('Salta riassunto', 100);
      expect([59, 60, 97, 98, 100].map((s) => at(s, intro: from(60, 100))),
          [null, sigla, sigla, null, null]);
      expect([59, 60, 97, 98, 100].map((s) => at(s, recap: from(60, 100))),
          [null, riassunto, riassunto, null, null]);
      expect(at(70), isNull);
    });

    test('uno dopo l\'altra: da uno si arriva all\'altra', () {
      // Dexter 2x4: il riassunto finisce due secondi prima della sigla.
      final recap = from(0, 101), intro = from(103, 209);
      expect(at(0, recap: recap, intro: intro), ('Salta riassunto', 101));
      expect(at(101, recap: recap, intro: intro), isNull);
      expect(at(103, recap: recap, intro: intro), ('Salta sigla', 209));
    });

    test('accavallati vale il riassunto, e non si torna indietro', () {
      // The 100, 1x5.
      final recap = from(2, 70), intro = from(0, 40);
      expect(at(1, recap: recap, intro: intro), ('Salta sigla', 40));
      expect(at(40, recap: recap, intro: intro), ('Salta riassunto', 70));
      expect(at(70, recap: recap, intro: intro), isNull);
    });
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
