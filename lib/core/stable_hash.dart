import 'dart:convert';

/// 64-bit FNV-1a, sempre uguale fra avvii, versioni e dispositivi (a differenza
/// di `String.hashCode`). Riconosce un cambiamento, non resiste a un attacco.
String stableHash(String s) {
  var hash = 0xcbf29ce484222325;
  const prime = 0x100000001b3;
  for (final byte in utf8.encode(s)) {
    hash ^= byte;
    hash = hash * prime; // wraps at 64 bits, which is what we want
  }
  return hash.toUnsigned(64).toRadixString(16).padLeft(16, '0');
}
