import 'dart:convert';
import 'dart:math';

import 'package:cryptography/dart.dart';

const kPinLength = 4;

/// Quello che si salva al posto del PIN. Quattro cifre si trovano comunque per
/// tentativi da chi ha i file dell'app: serve contro chi ha in mano il
/// telecomando, non contro un tecnico.
String hashPin(String pin, {String? salt}) {
  final s = salt ??
      base64UrlEncode(List.generate(12, (_) => Random.secure().nextInt(256)));
  final digest = const DartSha256().hashSync(utf8.encode('$s:$pin')).bytes;
  return '$s\$${base64UrlEncode(digest)}';
}

bool verifyPin(String pin, String stored) =>
    hashPin(pin, salt: stored.split(r'$').first) == stored;

/// Dopo cinque errori si aspetta mezzo minuto: a mano, provare tutte le
/// combinazioni diventa questione di giorni.
class PinAttempts {
  static const maxErrors = 5;
  static const pause = Duration(seconds: 30);

  int _errors = 0;
  DateTime? _until;

  Duration? waiting(DateTime now) {
    final until = _until;
    return until != null && now.isBefore(until) ? until.difference(now) : null;
  }

  void failed(DateTime now) {
    if (++_errors < maxErrors) return;
    _errors = 0;
    _until = now.add(pause);
  }

  void succeeded() {
    _errors = 0;
    _until = null;
  }
}
