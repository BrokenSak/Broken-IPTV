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
    expect(delays, hasLength(ReconnectPolicy.maxAttempts));
    expect(delays.last, const Duration(seconds: 6));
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
}
