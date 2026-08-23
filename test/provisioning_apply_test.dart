import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/data/services/provisioning_service.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/state/profile_providers.dart';
import 'package:broken_iptv/state/provisioning_providers.dart';
import 'package:broken_iptv/state/sync_providers.dart';

import 'profile_flow_test.dart' show FakeSecureCredentialsService;

/// Cosa succede quando la playlist mandata dal pannello arriva sul
/// dispositivo. Senza widget: qui interessa l'effetto sui dati.
class _FakeProvisioning implements ProvisioningService {
  _FakeProvisioning(this.answer);

  ProvisionedProfile? answer;
  int calls = 0;

  @override
  Future<ProvisionedProfile?> fetch({
    required String endpoint,
    required String code,
  }) async {
    calls++;
    return answer;
  }
}

ProvisionedProfile _profile({
  int updatedAt = 1000,
  String host = 'http://esempio.tv:8080',
  String name = 'Casa',
  String? syncCode,
  bool fromAccount = false,
}) =>
    ProvisionedProfile(
      name: name,
      host: host,
      username: 'mamma',
      password: 'segreta',
      updatedAt: updatedAt,
      syncCode: syncCode,
      fromAccount: fromAccount,
    );

void main() {
  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('broken_iptv_apply');
    await StorageService.init(testPath: dir.path);
  });

  setUp(() async {
    // Ogni test parte da un dispositivo vergine.
    await StorageService.prefsBox.clear();
    for (final p in StorageService.profilesBox.keys.toList()) {
      await StorageService.profilesBox.delete(p);
    }
  });

  ProviderContainer containerWith(_FakeProvisioning service) {
    final container = ProviderContainer(overrides: [
      provisioningServiceProvider.overrideWithValue(service),
      secureCredentialsServiceProvider
          .overrideWithValue(FakeSecureCredentialsService()),
    ]);
    addTearDown(container.dispose);
    return container;
  }

  test('la playlist arrivata diventa il profilo attivo', () async {
    final container = containerWith(_FakeProvisioning(_profile()));

    final applied =
        await container.read(provisioningProvider.notifier).checkAndApply();

    expect(applied, isTrue);
    final profiles = container.read(profilesProvider);
    expect(profiles, hasLength(1));
    expect(profiles.single.name, 'Casa');
    expect(profiles.single.username, 'mamma');
    expect(container.read(selectedProfileIdProvider), profiles.single.id);
  });

  test('lo stesso invio non si riapplica al secondo giro', () async {
    final service = _FakeProvisioning(_profile());
    final container = containerWith(service);
    final notifier = container.read(provisioningProvider.notifier);

    expect(await notifier.checkAndApply(), isTrue);
    expect(await notifier.checkAndApply(), isFalse);
    expect(container.read(profilesProvider), hasLength(1));
    expect(service.calls, 2, reason: 'chiede comunque: è il confronto a fermarlo');
  });

  test('una correzione dal pannello sostituisce la stessa playlist, non ne aggiunge una',
      () async {
    // È il motivo per cui il pannello serve: cambi l'indirizzo una volta e
    // ogni dispositivo si allinea. Se ne aggiungesse una seconda, l'utente si
    // ritroverebbe due playlist e una rotta.
    final service = _FakeProvisioning(_profile(host: 'http://vecchio.tv:8080'));
    final container = containerWith(service);
    final notifier = container.read(provisioningProvider.notifier);
    await notifier.checkAndApply();
    final firstId = container.read(profilesProvider).single.id;

    service.answer = _profile(host: 'http://nuovo.tv:8080', updatedAt: 2000);
    expect(await notifier.checkAndApply(), isTrue);

    final profiles = container.read(profilesProvider);
    expect(profiles, hasLength(1));
    expect(profiles.single.id, firstId);
    expect(profiles.single.host, contains('nuovo.tv'));
  });

  test('il codice di gruppo diventa il codice di sincronizzazione', () async {
    // Così i due dispositivi della stessa persona si allineano senza che
    // nessuno digiti niente.
    final container = containerWith(
      _FakeProvisioning(_profile(syncCode: 'MNPQRSTUVWXY')),
    );

    await container.read(provisioningProvider.notifier).checkAndApply();

    expect(container.read(syncProvider).code, 'MNPQRSTUVWXY');
  });

  test('senza codice di gruppo la sincronizzazione resta com era', () async {
    final container = containerWith(_FakeProvisioning(_profile()));

    await container.read(provisioningProvider.notifier).checkAndApply();

    expect(container.read(syncProvider).code, isNull);
  });

  test('se l utenza spegne i preferiti condivisi il dispositivo smette',
      () async {
    // Il pannello è l'unico interruttore: nell'app non si può più togliere un
    // codice a mano, quindi se restasse qui il dispositivo continuerebbe a
    // bussare a un blob che il server rifiuta (403 sync_disabled) e mostrerebbe
    // un errore per una cosa che nessuno ha chiesto.
    final service = _FakeProvisioning(
      _profile(syncCode: 'MNPQRSTUVWXY', fromAccount: true),
    );
    final container = containerWith(service);
    await container.read(provisioningProvider.notifier).checkAndApply();
    expect(container.read(syncProvider).code, 'MNPQRSTUVWXY');

    // Stessa utenza, interruttore spento e playlist ri-salvata dal pannello.
    service.answer = _profile(updatedAt: 2000, fromAccount: true);
    await container.read(provisioningProvider.notifier).checkAndApply();

    expect(container.read(syncProvider).code, isNull);
  });

  test('un invio vecchio senza codice non spegne una sincronizzazione già attiva',
      () async {
    // Nel formato pre-utenze l'assenza del codice vuol dire "non pervenuto",
    // non "spento": un dispositivo configurato allora poteva avere un codice
    // messo a mano.
    final service = _FakeProvisioning(_profile(syncCode: 'MNPQRSTUVWXY'));
    final container = containerWith(service);
    await container.read(provisioningProvider.notifier).checkAndApply();

    service.answer = _profile(updatedAt: 2000);
    await container.read(provisioningProvider.notifier).checkAndApply();

    expect(container.read(syncProvider).code, 'MNPQRSTUVWXY');
  });

  group('il codice del dispositivo è suo (84° giro)', () {
    // ⚠️ Segnalato dall'utente: «sull'exe e sul cell ho lo stesso codice, è
    // possibile?». Sì: il codice del dispositivo veniva **copiato** dal codice
    // di sincronizzazione quando ce n'era già uno, regola che aveva senso
    // finché il codice di sync era di una persona sola (67° giro). Dal 70°
    // giro è quello dell'**utenza**, condiviso da tutti i suoi dispositivi —
    // quindi due dispositivi finivano per mostrare lo stesso codice, e per il
    // pannello erano un dispositivo solo.
    test('non si copia dal codice di sincronizzazione', () async {
      await StorageService.prefsBox.put('sync_code', 'MNPQRSTUVWXY');

      final codice = DeviceCode.read();

      expect(codice, isNot('MNPQRSTUVWXY'),
          reason: 'due dispositivi della stessa utenza avrebbero lo stesso codice');
      expect(codice.length, 12);
    });

    test('una volta creato non cambia più da solo', () async {
      final primo = DeviceCode.read();
      await StorageService.prefsBox.put('sync_code', 'MNPQRSTUVWXY');

      expect(DeviceCode.read(), primo,
          reason: 'cambiarlo di nascosto scollegherebbe il dispositivo dal pannello');
    });

    test("rigenera() dà un'identità nuova, ed è l'unico modo", () async {
      final primo = DeviceCode.read();

      final secondo = DeviceCode.rigenera();

      expect(secondo, isNot(primo));
      expect(DeviceCode.read(), secondo, reason: 'ed è quello che resta');
    });
  });

  test('la sincronizzazione si riallinea anche senza niente da applicare',
      () async {
    // ⚠️ Dall'81° giro un 403 butta via il codice di sincronizzazione. Se il
    // riallineamento stesse dopo il controllo "c'è qualcosa di nuovo?", il
    // dispositivo non lo riadotterebbe mai più — l'utenza non ha motivo di
    // essere risalvata. Trovato sul PC dell'utente: "Non attiva" mentre la sua
    // utenza aveva i preferiti condivisi accesi.
    final service = _FakeProvisioning(
      _profile(syncCode: 'MNPQRSTUVWXY', fromAccount: true),
    );
    final container = containerWith(service);
    await container.read(provisioningProvider.notifier).checkAndApply();
    expect(container.read(syncProvider).code, 'MNPQRSTUVWXY');

    // Il server dice di no e il dispositivo si spegne da solo...
    container.read(syncProvider.notifier).disable(refused: true);
    expect(container.read(syncProvider).code, isNull);

    // ...poi ricontrolla: stesso invio, niente di nuovo da applicare.
    final applicato =
        await container.read(provisioningProvider.notifier).checkAndApply();

    expect(applicato, isFalse, reason: 'la playlist non si riapplica');
    expect(container.read(syncProvider).code, 'MNPQRSTUVWXY',
        reason: "ma il codice dell'utenza si': lo dice lei che e' acceso");
  });

  test('niente in attesa: non tocca nulla', () async {
    final container = containerWith(_FakeProvisioning(null));

    expect(
      await container.read(provisioningProvider.notifier).checkAndApply(),
      isFalse,
    );
    expect(container.read(profilesProvider), isEmpty);
  });
}
