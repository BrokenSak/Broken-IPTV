import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/adult_pin.dart';
import '../data/services/storage_service.dart';
import '../data/services/synced_settings.dart';

class AdultLock {
  const AdultLock({required this.hasPin, required this.unlocked});

  final bool hasPin;
  final bool unlocked;

  /// Serve il PIN per vedere il gruppo Adulti.
  bool get locked => hasPin && !unlocked;
}

/// Il PIN del gruppo Adulti. Facoltativo: senza, il gruppo resta com'era —
/// chiuso in fondo all'elenco.
///
/// ⚠️ Sbloccare vale finché l'app resta davanti: uscendo si richiude
/// ([lock], chiamato da `app.dart`), se no chi prende il telecomando dopo di
/// te trova aperto. Il PIN si sincronizza, lo sblocco no.
class AdultLockNotifier extends Notifier<AdultLock> {
  static const _key = SyncedSettings.adultPin;
  final attempts = PinAttempts();

  String? get _stored => StorageService.prefsBox.get(_key) as String?;

  @override
  AdultLock build() => AdultLock(hasPin: _stored != null, unlocked: false);

  bool unlock(String pin) {
    if (!check(pin)) return false;
    state = AdultLock(hasPin: state.hasPin, unlocked: true);
    return true;
  }

  bool check(String pin) {
    final now = DateTime.now();
    final stored = _stored;
    if (stored == null) return true;
    if (attempts.waiting(now) != null) return false;
    if (!verifyPin(pin, stored)) {
      attempts.failed(now);
      return false;
    }
    attempts.succeeded();
    return true;
  }

  void lock() {
    if (state.unlocked) state = AdultLock(hasPin: state.hasPin, unlocked: false);
  }

  void setPin(String pin) {
    SyncedSettings.put(_key, hashPin(pin));
    state = const AdultLock(hasPin: true, unlocked: false);
  }

  void removePin() {
    SyncedSettings.remove(_key);
    state = const AdultLock(hasPin: false, unlocked: false);
  }
}

final adultLockProvider =
    NotifierProvider<AdultLockNotifier, AdultLock>(AdultLockNotifier.new);
