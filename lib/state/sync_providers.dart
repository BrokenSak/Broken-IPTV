import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/playback_activity.dart';
import '../data/repositories/sync_repository.dart';
import '../data/services/local_cache.dart';
import '../data/services/playlist_scope.dart';
import '../data/services/storage_service.dart';
import '../data/services/sync_merge.dart';
import '../data/services/sync_service.dart';
import '../data/services/sync_tombstones.dart';
import 'adult_lock_provider.dart';
import 'favorites_providers.dart';
import 'player_settings_providers.dart';
import 'profile_providers.dart';
import 'watch_progress_providers.dart';

/// Address of the sync backend: our own Cloudflare Worker (source and deploy
/// steps in `sync_worker/`). Not a secret — the data is encrypted with the sync
/// code, which never leaves the devices — so it ships in the app and a new
/// device only needs the code.
const kDefaultSyncEndpoint = 'https://broken-iptv-sync.bknsync.workers.dev';

/// Never hammer the backend: two triggers closer than this do one round trip.
const _kMinInterval = Duration(seconds: 30);

/// Quanto si aspetta dopo una modifica prima di mandarla: chi mette tre
/// preferiti di fila fa un invio solo.
const _kSettle = Duration(seconds: 10);

/// Whether the automatic trigger should actually do a round trip.
///
/// Pure so the rules are testable — they decide when your progress leaves the
/// device, and getting them wrong looks exactly like "sync is broken".
///
/// - [playing] vetoes everything: never compete with a running stream for the
///   network. The player calls this again the moment it closes, which is when
///   the progress is final anyway.
/// - [leaving] lifts that veto and [minInterval]: the stream stops with the app,
///   and there may be no next time.
/// - [changed] is the write-budget guard: nothing new, no request at all.
bool shouldAutoSync({
  required bool enabled,
  required bool running,
  required bool playing,
  required Duration? sinceLastAttempt,
  required bool changed,
  bool leaving = false,
  Duration minInterval = _kMinInterval,
}) {
  if (!enabled || running || !changed) return false;
  if (leaving) return true;
  if (playing) return false;
  return sinceLastAttempt == null || sinceLastAttempt >= minInterval;
}

/// Ogni quanto, al massimo, tornare sull'app fa rileggere il server.
///
/// Su Windows ogni cambio di finestra è un rientro, e il piano gratuito conta le
/// richieste.
const _kResumeInterval = Duration(minutes: 1);

/// Se tornare in primo piano deve far scaricare ciò che hanno fatto gli altri
/// dispositivi. Pura, come [shouldAutoSync].
///
/// Qui non si guarda se è cambiato qualcosa *in locale*: la novità, se c'è, sta
/// dall'altra parte. Senza, un'app lasciata aperta sulla TV non vedeva quello
/// che avevi guardato sul telefono finché non la chiudevi.
bool shouldSyncOnResume({
  required bool enabled,
  required bool running,
  required bool playing,
  required Duration? sinceLastSync,
  Duration minInterval = _kResumeInterval,
}) {
  if (!enabled || running || playing) return false;
  return sinceLastSync == null || sinceLastSync >= minInterval;
}

/// Com'è finito l'**ultimo tentativo**, ricordato fra un avvio e l'altro:
/// avere un codice in tasca non vuol dire che la sincronizzazione funzioni.
enum SyncOutcome {
  /// Nessun tentativo di cui si sappia qualcosa.
  mai,

  /// Giro completo riuscito.
  ok,

  /// Tentativo fallito (rete, servizio irraggiungibile).
  fallita,
}

/// Cosa è vero della sincronizzazione **adesso**, in una parola.
enum SyncTruth {
  /// Nessuno l'ha accesa su questo dispositivo.
  spenta,

  /// C'è il codice ma un giro completo non è mai riuscito.
  maiRiuscita,

  /// Ha funzionato in passato, l'ultimo tentativo no.
  nonRiuscita,

  /// Funziona.
  attiva,
}

/// La regola, pura e testata: "attiva" vuol dire che **l'ultimo giro completo è
/// andato a buon fine**, non che c'è un codice salvato.
SyncTruth syncTruth({
  required bool hasCode,
  required SyncOutcome outcome,
  required DateTime? lastSyncAt,
}) {
  if (!hasCode) return SyncTruth.spenta;
  if (lastSyncAt == null) return SyncTruth.maiRiuscita;
  if (outcome == SyncOutcome.fallita) return SyncTruth.nonRiuscita;
  return SyncTruth.attiva;
}

class SyncState {
  const SyncState({
    this.code,
    this.endpoint = '',
    this.running = false,
    this.lastSyncAt,
    this.error,
    this.outcome = SyncOutcome.mai,
  });

  /// The shared secret. Null = sync off.
  final String? code;
  final String endpoint;
  final bool running;
  final DateTime? lastSyncAt;
  final String? error;

  /// Come è finito l'ultimo tentativo (ricordato fra un avvio e l'altro).
  final SyncOutcome outcome;

  /// C'è un codice e un indirizzo: **configurata**, che non vuol dire
  /// funzionante — per quello c'è [truth].
  bool get enabled => code != null && endpoint.trim().isNotEmpty;

  SyncTruth get truth =>
      syncTruth(hasCode: enabled, outcome: outcome, lastSyncAt: lastSyncAt);

  SyncState copyWith({
    String? code,
    bool clearCode = false,
    String? endpoint,
    bool? running,
    DateTime? lastSyncAt,
    bool clearLastSync = false,
    String? error,
    bool clearError = false,
    SyncOutcome? outcome,
  }) {
    return SyncState(
      code: clearCode ? null : (code ?? this.code),
      endpoint: endpoint ?? this.endpoint,
      running: running ?? this.running,
      lastSyncAt: clearLastSync ? null : (lastSyncAt ?? this.lastSyncAt),
      error: clearError ? null : (error ?? this.error),
      outcome: outcome ?? this.outcome,
    );
  }
}

final syncServiceProvider = Provider<SyncService>((ref) => SyncService());
final syncRepositoryProvider = Provider<SyncRepository>(
    (ref) => SyncRepository(ref.watch(secureCredentialsServiceProvider)));

/// Keeps favourites, "continua a guardare", playlists and settings the same on
/// every device.
///
/// One round trip does the whole job: read the remote blob, merge it with the
/// local one (pure, see `sync_merge.dart`), write back whichever side changed.
/// Uploads are the scarce resource on the free tier, so [syncIfChanged] — the
/// one the app calls automatically — fingerprints the local state first and
/// does nothing at all when it matches what we last pushed.
class SyncNotifier extends Notifier<SyncState> {
  static const _codeKey = 'sync_code';
  static const _endpointKey = 'sync_endpoint';
  static const _lastAtKey = 'sync_last_at';
  static const _fingerprintKey = 'sync_last_fingerprint';
  static const _outcomeKey = 'sync_last_outcome';

  /// Presente quando il codice è nato (o è già passato) sul formato cifrato:
  /// allora il vecchio non si interroga più, perché quell'indirizzo contiene il
  /// codice in chiaro.
  static const _encryptedKey = 'sync_encrypted';

  /// Tentativi quando un altro dispositivo scrive nello stesso momento.
  static const _kMaxAttempts = 4;

  /// L'ultimo invio automatico e l'ultimo giro completo. Separati apposta: se
  /// rientrare nell'app contasse come invio, un preferito aggiunto subito dopo
  /// non partirebbe più uscendo.
  DateTime? _lastAutoPush;
  DateTime? _lastRound;
  Timer? _pending;
  Future<void>? _inFlight;

  /// La versione che stava sul server all'ultimo giro senza niente da inviare.
  String? _seen;

  @override
  SyncState build() {
    ref.onDispose(() => _pending?.cancel());
    final prefs = StorageService.prefsBox;
    final lastAt = (prefs.get(_lastAtKey) as num?)?.toInt();
    // An empty stored value falls back to the shipped default too: an early
    // build had no default, so a device that opened Settings back then could
    // have saved a blank endpoint and would otherwise never pick the new one up.
    final stored = (prefs.get(_endpointKey) as String?)?.trim();
    return SyncState(
      code: prefs.get(_codeKey) as String?,
      endpoint: (stored == null || stored.isEmpty) ? kDefaultSyncEndpoint : stored,
      lastSyncAt: lastAt == null ? null : DateTime.fromMillisecondsSinceEpoch(lastAt),
      outcome: _readOutcome(prefs.get(_outcomeKey) as String?),
    );
  }

  static SyncOutcome _readOutcome(String? stored) {
    for (final o in SyncOutcome.values) {
      if (o.name == stored) return o;
    }
    return SyncOutcome.mai;
  }

  void _rememberOutcome(SyncOutcome outcome) {
    StorageService.prefsBox.put(_outcomeKey, outcome.name);
  }

  String? get _pushedFingerprint => StorageService.prefsBox.get(_fingerprintKey) as String?;

  /// Returns false when [raw] isn't a valid code (the UI says so).
  bool setCode(String raw) {
    final code = normalizeSyncCode(raw);
    if (code == null) return false;
    _forget();
    // ⚠️ Ciò che è stato tolto da qui prima di collegarsi non va tolto agli
    // altri: chi inserisce un codice vuole ricevere, non cancellare.
    for (final section in const [
      SyncTombstones.favorites,
      SyncTombstones.progress,
      SyncTombstones.playlists,
      SyncTombstones.settings,
    ]) {
      SyncTombstones.retainOnly(section, const {});
    }
    StorageService.prefsBox.put(_codeKey, code);
    StorageService.prefsBox.put(_encryptedKey, true);
    state = state.copyWith(
      code: code,
      clearError: true,
      clearLastSync: true,
      outcome: SyncOutcome.mai,
    );
    return true;
  }

  /// Si collega a un codice che esiste già; torna cosa dire se non si può.
  ///
  /// ⚠️ Un codice sbagliato di una lettera è un codice valido, solo di nessuno:
  /// senza guardare prima si leggerebbe "Attiva" e non arriverebbe mai niente.
  Future<String?> join(String raw) async {
    final code = normalizeSyncCode(raw);
    if (code == null) return 'Servono 12 caratteri.';
    state = state.copyWith(running: true);
    try {
      final there = await ref
          .read(syncServiceProvider)
          .fetch(endpoint: state.endpoint.trim(), code: code);
      if (there == null) {
        return 'Nessun dispositivo usa questo codice. Controlla di averlo scritto '
            'giusto e che l\'app sia aggiornata anche sul dispositivo dove l\'hai letto.';
      }
    } catch (_) {
      return 'Non riesco a collegarmi. Controlla la connessione e riprova.';
    } finally {
      if (ref.mounted) state = state.copyWith(running: false);
    }
    if (!ref.mounted) return null;
    setCode(code);
    await syncNow();
    return null;
  }

  /// A brand-new code for this device to share with the others.
  String createCode() {
    final code = generateSyncCode();
    setCode(code);
    return code;
  }

  /// Stops syncing on this device. Local favourites/progress stay untouched,
  /// and the blob stays on the server for the other devices.
  void disable() {
    _forget();
    state = state.copyWith(
      clearCode: true,
      clearError: true,
      clearLastSync: true,
      outcome: SyncOutcome.mai,
    );
  }

  /// Un codice nuovo non eredita niente da quello di prima: né cosa era già
  /// stato inviato, né com'era andata.
  void _forget() {
    final prefs = StorageService.prefsBox;
    prefs.delete(_codeKey);
    prefs.delete(_fingerprintKey);
    prefs.delete(_lastAtKey);
    prefs.delete(_outcomeKey);
    prefs.delete(_encryptedKey);
    _pending?.cancel();
    _pending = null;
    _lastAutoPush = null;
    _lastRound = null;
    _seen = null;
  }

  /// Full round trip: read, merge, write back whichever side changed.
  Future<void> syncNow() async {
    if (!state.enabled || state.running) return;
    await (_inFlight = _round(state.endpoint.trim(), state.code!));
  }

  Future<void> _round(String endpoint, String code) async {
    _lastRound = clock.now();
    state = state.copyWith(running: true, clearError: true);
    try {
      final fingerprint = await _roundTrip(endpoint, code);
      if (!ref.mounted) return;
      if (fingerprint == null) {
        state = state.copyWith(running: false);
        return;
      }
      final now = clock.now();
      StorageService.prefsBox.put(_lastAtKey, now.millisecondsSinceEpoch);
      StorageService.prefsBox.put(_fingerprintKey, fingerprint);
      StorageService.prefsBox.put(_encryptedKey, true);
      _rememberOutcome(SyncOutcome.ok);
      state = state.copyWith(
        running: false,
        lastSyncAt: now,
        clearError: true,
        outcome: SyncOutcome.ok,
      );
    } catch (_) {
      if (!ref.mounted) return;
      if (state.code != code) {
        state = state.copyWith(running: false);
        return;
      }
      _rememberOutcome(SyncOutcome.fallita);
      state = state.copyWith(
        running: false,
        outcome: SyncOutcome.fallita,
        error: 'Sincronizzazione non riuscita. Riprova fra poco.',
      );
    }
  }

  /// Ritorna l'impronta di ciò che ora sta sul server, o null se nel frattempo
  /// il codice è cambiato (o la sincronizzazione è stata spenta).
  Future<String?> _roundTrip(String endpoint, String code) async {
    final repo = ref.read(syncRepositoryProvider);
    final service = ref.read(syncServiceProvider);
    bool stale() => !ref.mounted || state.code != code;

    // Il caso di gran lunga più comune, ogni due minuti con l'app aperta: niente
    // di nuovo né qui né là. Se ne accorge il server, senza rifondere tutto.
    final pushed = _pushedFingerprint;
    final known = _seen != null && syncFingerprint(repo.readLocal()) == pushed ? _seen : null;

    for (var attempt = 1;; attempt++) {
      final snapshot = await service.fetch(
          endpoint: endpoint, code: code, known: attempt == 1 ? known : null);
      if (attempt == 1 && known != null && snapshot?.etag == known) {
        return stale() ? null : pushed;
      }
      _seen = null;
      var remoteJson = snapshot?.blob;
      if (snapshot == null && StorageService.prefsBox.get(_encryptedKey) != true) {
        final legacy = await service.fetchLegacy(endpoint: endpoint, code: code);
        remoteJson =
            legacy == null ? null : scopeLegacyBlob(legacy, PlaylistScope.current);
      }
      if (stale()) return null;
      final remote = remoteJson == null ? SyncBlob.empty : SyncBlob.fromJson(remoteJson);

      // Letto DOPO la rete: nei secondi di attesa puoi aver visto o aggiunto
      // qualcosa, e fondere una copia vecchia lo cancellerebbe.
      final local = repo.readLocal(remote);
      final merged = mergeSyncBlobs(
        local,
        remote,
        nowMs: clock.now().millisecondsSinceEpoch,
      );
      final mergedFp = syncFingerprint(merged);

      if (mergedFp != syncFingerprint(local)) {
        final applied = await repo.applyMerged(merged);
        if (!ref.mounted) return null;
        // Anche se nel frattempo è stata spenta: ciò che è arrivato è sul disco.
        if (applied.catalogs) await clearCatalogCache();
        if (!ref.mounted) return null;
        if (applied.playlists) ref.invalidate(profilesProvider);
        if (applied.settings) ref.invalidate(playerSettingsProvider);
        // Solo se è cambiato: rileggerlo richiude gli Adulti in faccia a chi guarda.
        if (applied.pin) ref.invalidate(adultLockProvider);
        if (applied.favorites) ref.invalidate(favoritesProvider);
        if (applied.progress) ref.invalidate(watchProgressProvider);
        if (stale()) return null;
      }
      if (snapshot != null && mergedFp == syncFingerprint(remote)) {
        _seen = snapshot.etag;
        return mergedFp;
      }
      try {
        await service.push(
          endpoint: endpoint,
          code: code,
          blob: merged.toJson(),
          etag: snapshot?.etag,
        );
        return stale() ? null : mergedFp;
      } on SyncConflictException {
        if (stale()) return null;
        if (attempt >= _kMaxAttempts) rethrow;
      }
    }
  }

  /// The automatic trigger (app going to background, window closing, player
  /// closed). Skips the network entirely when nothing changed since the last
  /// push — which is the common case, and keeps the free tier's write budget
  /// for real edits.
  ///
  /// [leaving]: l'app si sta chiudendo o va in secondo piano.
  Future<void> syncIfChanged({bool leaving = false}) async {
    if (leaving && state.running) await _inFlight;
    if (!ref.mounted || !state.enabled) return;
    final last = _lastAutoPush;
    bool go({required bool changed}) => shouldAutoSync(
          enabled: state.enabled,
          running: state.running,
          playing: PlaybackActivity.active,
          sinceLastAttempt: last == null ? null : clock.now().difference(last),
          leaving: leaving,
          changed: changed,
        );
    // Prima le domande che non costano niente: l'impronta rilegge tutto.
    if (!go(changed: true)) {
      touched();
      return;
    }
    final local = ref.read(syncRepositoryProvider).readLocal();
    if (!go(changed: syncFingerprint(local) != _pushedFingerprint)) return;
    _lastAutoPush = clock.now();
    await syncNow();
  }

  /// Qualcosa è cambiato su questo dispositivo: fra poco si manda, senza
  /// aspettare che l'app vada in secondo piano.
  void touched() {
    if (!state.enabled || _pending != null || PlaybackActivity.active) return;
    final last = _lastAutoPush;
    final free = last == null
        ? Duration.zero
        : _kMinInterval + const Duration(seconds: 1) - clock.now().difference(last);
    _pending = Timer(free > _kSettle ? free : _kSettle, () {
      _pending = null;
      unawaited(syncIfChanged());
    });
  }

  /// L'app è tornata in primo piano, o ci sta da un po': vedi
  /// [shouldSyncOnResume].
  Future<void> syncOnResume() async {
    final last = _lastRound;
    if (!shouldSyncOnResume(
      enabled: state.enabled,
      running: state.running,
      playing: PlaybackActivity.active,
      sinceLastSync: last == null ? null : clock.now().difference(last),
    )) {
      return;
    }
    await syncNow();
  }
}

final syncProvider = NotifierProvider<SyncNotifier, SyncState>(SyncNotifier.new);
