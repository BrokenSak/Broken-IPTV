import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/core/reconnect_policy.dart';

void main() {
  test('uno stream morto esaurisce i tentativi invece di riprovare per sempre', () {
    final policy = ReconnectPolicy();
    final delays = <Duration>[];
    for (var d = policy.next(); d != null; d = policy.next()) {
      delays.add(d);
      // Il player torna a zero a ogni apertura: non è riproduzione.
      expect(policy.advanced(Duration.zero), isFalse);
    }
    // Mai partito: ci si arrende prima.
    expect(delays, hasLength(ReconnectPolicy.maxFirstAttempts));
    expect(delays.reduce((a, b) => a + b), lessThan(const Duration(seconds: 15)));
  });

  test('ciò che stava andando si insegue più a lungo, un altro contenuto no', () {
    final policy = ReconnectPolicy();
    int tries() {
      var n = 0;
      while (policy.next() != null) {
        n++;
      }
      return n;
    }

    for (var ms = 0; ms <= 3500; ms += 500) {
      policy.advanced(Duration(milliseconds: ms));
    }
    expect(tries(), ReconnectPolicy.maxAttempts);
    policy.reset();
    expect(tries(), ReconnectPolicy.maxFirstAttempts);
  });

  test('«Riprova» riparte dal formato di sempre', () {
    final policy = ReconnectPolicy()..next()..next();
    expect(policy.tryOtherFormat, isTrue);
    policy.reset();
    expect(policy.tryOtherFormat, isFalse);
  });

  test('si prova anche l\'altro formato', () {
    final policy = ReconnectPolicy();
    final tried = [
      for (var i = 0; i < 4; i++)
        () {
          policy.next();
          return policy.tryOtherFormat;
        }(),
    ];
    expect(tried, [false, true, false, true]);
  });

  test('il conto riparte solo quando il video scorre davvero', () {
    final policy = ReconnectPolicy()..next();
    expect(policy.advanced(const Duration(seconds: 1)), isFalse);
    expect(policy.advanced(const Duration(hours: 1)), isFalse, reason: 'è un salto');
    expect(policy.attempts, 1);
    var stable = false;
    for (var ms = 0; ms <= 3000; ms += 500) {
      stable = policy.advanced(Duration(hours: 1, milliseconds: ms)) || stable;
    }
    expect(stable, isTrue);
    expect(policy.attempts, 0);
  });

  test('una riga del registro non è una caduta', () {
    for (final line in [
      'Error decoding audio.',
      'Error while decoding frame!',
      'Could not open/initialize audio device -> no sound.',
      "Failed to initialize a decoder for codec 'truehd'.",
      'Cannot seek in this stream.',
      "You can force it with '--force-seekable=yes'.",
    ]) {
      expect(isHarmlessStreamError(line), isTrue, reason: line);
    }
    for (final line in [
      'Failed to open http://x.example/live/U/P/1.ts.',
      'Failed to recognize file format.',
      'No video or audio streams selected.',
      'tcp: Connection to tcp://x.example:80 failed: Connection refused',
    ]) {
      expect(isHarmlessStreamError(line), isFalse, reason: line);
    }
  });

  group('il flusso è finito', () {
    StreamEnd at(int seconds, {int total = 7200, bool isLocal = false, int? lastDrop}) =>
        streamEnd(
          position: Duration(seconds: seconds),
          duration: Duration(seconds: total),
          isLocal: isLocal,
          lastDrop: lastDrop == null ? null : Duration(seconds: lastDrop),
        );

    test('in fondo è la fine', () {
      expect(at(7199), StreamEnd.finished);
      expect(at(7180), StreamEnd.finished);
    });

    test('a metà il server ha chiuso prima', () {
      expect(at(3000), StreamEnd.dropped);
      // Al 96% mancano ancora cinque minuti di film.
      expect(at(6900), StreamEnd.dropped);
    });

    test('due volte nello stesso punto: il file finisce lì', () {
      // Durata scritta male: è finito, non "lasciato a metà".
      expect(at(7000, lastDrop: 6998), StreamEnd.finished);
      // Mezzo film che manca non è un film visto.
      expect(at(3002, lastDrop: 3000), StreamEnd.truncated);
      expect(at(3600, lastDrop: 3000), StreamEnd.dropped);
    });

    test('senza sapere quanto dura si prova una volta a ricollegarsi', () {
      expect(at(100, total: 0), StreamEnd.dropped);
      expect(at(100, total: 0, lastDrop: 100), StreamEnd.finished);
      expect(at(100, total: 0, isLocal: true), StreamEnd.finished);
    });

    test('un file scaricato a metà non si aggiusta ricollegandosi', () {
      expect(at(3000, isLocal: true), StreamEnd.truncated);
      expect(at(7000, isLocal: true), StreamEnd.finished);
      expect(at(7199, isLocal: true), StreamEnd.finished);
    });
  });

  test('un avviso al posto del film si riconosce dalla durata', () {
    bool notice(int seconds, int known) =>
        isPanelNotice(Duration(seconds: seconds), known: Duration(seconds: known));
    expect(notice(15, 6000), isTrue);
    expect(notice(240, 240), isFalse, reason: 'una puntata corta');
    expect(notice(5400, 12000), isFalse, reason: 'un\'altra versione del film');
    expect(notice(15, 0), isFalse, reason: 'mai visto: non si sa quanto dura');
    expect(notice(0, 6000), isFalse, reason: 'la durata non è ancora arrivata');
  });

  test('il messaggio finale non porta mai indirizzi', () {
    for (final isLive in [true, false]) {
      for (final isLocal in [true, false]) {
        for (final cut in [true, false]) {
          expect(streamFailureText(isLive: isLive, isLocal: isLocal, cut: cut),
              isNot(contains('http')));
        }
      }
    }
  });
}
