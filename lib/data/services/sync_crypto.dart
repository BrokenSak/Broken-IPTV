import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Ciò che si ricava dal codice di sincronizzazione.
///
/// Dal codice escono due cose indipendenti: [id], che dice al server *quale*
/// blob, e [key], che lo apre e non lascia mai il dispositivo. Il server vede
/// solo la prima, quindi non può leggere ciò che conserva.
///
/// Conta perché dentro "Continua a guardare" ci sono gli indirizzi dei film, e
/// con Xtream Codes l'indirizzo **contiene utente e password**.
class SyncKeys {
  const SyncKeys({required this.id, required this.key});

  /// 64 cifre esadecimali.
  final String id;

  /// 256 bit, AES-GCM.
  final List<int> key;
}

/// ⚠️ Cambiare uno qualsiasi di questi valori scollega ogni dispositivo già
/// sincronizzato: calcolerebbe un altro id e un'altra chiave.
const _kSalt = 'broken-iptv-sync-v2';
const _kIterations = 20000;

SyncKeys? _last;
String? _lastCode;

/// Deriva [SyncKeys] dal codice, in un isolate: su un Firestick PBKDF2 si
/// sente, e non deve fermare l'interfaccia. Il risultato resta in memoria.
Future<SyncKeys> deriveSyncKeys(String code) async {
  final cached = _last;
  if (cached != null && _lastCode == code) return cached;
  final keys = await Isolate.run(() => _derive(code));
  _last = keys;
  _lastCode = code;
  return keys;
}

Future<SyncKeys> _derive(String code) async {
  final master = await Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: _kIterations,
    bits: 256,
  ).deriveKey(
    secretKey: SecretKey(utf8.encode(code)),
    nonce: utf8.encode(_kSalt),
  );
  Future<List<int>> branch(String label) async =>
      (await Hmac.sha256().calculateMac(utf8.encode(label), secretKey: master)).bytes;

  final id = await branch('id');
  return SyncKeys(
    id: [for (final b in id) b.toRadixString(16).padLeft(2, '0')].join(),
    key: await branch('chiave'),
  );
}

/// JSON → gzip → AES-GCM → base64 (nonce, cifrato e MAC in fila).
Future<String> encryptSyncPayload(Map<String, dynamic> payload, SyncKeys keys) async {
  final box = await AesGcm.with256bits().encrypt(
    gzip.encode(utf8.encode(jsonEncode(payload))),
    secretKey: SecretKey(keys.key),
  );
  return base64Encode(box.concatenation());
}

/// Lancia se il blob è corrotto o è di un altro codice. Chi chiama NON deve
/// scambiarlo per "vuoto": lo sovrascriverebbe.
Future<Map<String, dynamic>> decryptSyncPayload(String data, SyncKeys keys) async {
  final algorithm = AesGcm.with256bits();
  final clear = await algorithm.decrypt(
    SecretBox.fromConcatenation(
      Uint8List.fromList(base64Decode(data)),
      nonceLength: algorithm.nonceLength,
      macLength: algorithm.macAlgorithm.macLength,
    ),
    secretKey: SecretKey(keys.key),
  );
  return (jsonDecode(utf8.decode(gzip.decode(clear))) as Map).cast<String, dynamic>();
}
