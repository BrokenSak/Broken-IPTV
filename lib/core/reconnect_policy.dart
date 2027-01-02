/// Quante volte riprovare uno stream caduto, e quando ricominciare il conto.
///
/// ⚠️ "In riproduzione" non vuol dire niente: il player lo annuncia appena gli
/// si passa un indirizzo, prima di sapere se risponde. Azzerare il conto su
/// quell'annuncio faceva riprovare per sempre uno stream morto, senza mai
/// mostrare l'errore né provare l'altro formato. Qui conta solo il tempo che
/// **avanza davvero**.
class ReconnectPolicy {
  static const maxAttempts = 8;

  /// Per ciò che non è mai partito: insistere otto volte voleva dire più di un
  /// minuto di rotella prima di sapere che il canale è morto.
  static const maxFirstAttempts = 5;
  static const _stableAfter = Duration(seconds: 3);

  int _attempts = 0;
  bool _everPlayed = false;
  Duration? _last;
  Duration _played = Duration.zero;

  int get attempts => _attempts;

  /// Ogni due tentativi si prova l'altro contenitore (.ts ↔ .m3u8).
  bool get tryOtherFormat => _attempts > 0 && _attempts.isEven;

  /// L'attesa prima del prossimo tentativo, null quando è ora di arrendersi.
  Duration? next() {
    if (_attempts >= (_everPlayed ? maxAttempts : maxFirstAttempts)) return null;
    _attempts++;
    _restartCount();
    return Duration(milliseconds: (800 + 700 * _attempts).clamp(0, 6000));
  }

  /// La posizione è cambiata. True quando lo stream è di nuovo stabile.
  bool advanced(Duration position) {
    final last = _last;
    _last = position;
    if (last == null) return false;
    final step = position - last;
    // Un salto è un seek, non riproduzione.
    if (step <= Duration.zero || step > const Duration(seconds: 2)) return false;
    _played += step;
    if (_played < _stableAfter) return false;
    _attempts = 0;
    _everPlayed = true;
    return true;
  }

  /// Altro contenuto: si riparte da zero.
  void reset() {
    _attempts = 0;
    _everPlayed = false;
    _restartCount();
  }

  void _restartCount() {
    _last = null;
    _played = Duration.zero;
  }
}

/// Il motore chiama "errore" ogni riga del suo registro. Queste non fermano
/// niente: un pacchetto rovinato, un audio che il dispositivo non sa leggere.
/// Ricollegarsi a ognuna interrompeva canali sani.
bool isHarmlessStreamError(String message) => _harmless.hasMatch(message);

final _harmless = RegExp(
  r'^(Error (while )?decoding'
  r'|Could not open codec'
  r'|Failed to initialize a decoder'
  r'|Could not open/initialize audio device'
  r'|Cannot seek in this'
  r'|You can force it with)',
);

/// Il server non permette di spostarsi: né salti né ripresa da metà.
bool isSeekRefused(String message) => message.startsWith('Cannot seek in this');

/// Uno spostamento che il server ha rifiutato, o a cui non ha risposto. Il motore
/// lo scrive solo nel registro, e resta ad aspettare un video che non arriva.
bool isSeekFailure(String message) => message.startsWith('Seek failed');

/// Al posto del video è arrivato un avviso: finiti i collegamenti, certi
/// pannelli mandano un filmato di pochi secondi. [known] è quanto durava prima.
bool isPanelNotice(Duration duration, {required Duration known}) =>
    duration > Duration.zero &&
    duration < const Duration(minutes: 5) &&
    duration * 2 < known;

/// Dove ci si è fermati, quando il flusso finisce.
enum StreamEnd {
  /// È finito davvero.
  finished,

  /// Il server ha chiuso prima: ci si ricollega da lì.
  dropped,

  /// Il file si interrompe a metà, e ricollegarsi non serve.
  truncated,
}

/// ⚠️ Il motore annuncia allo stesso modo la fine di un film e un server che
/// chiude a metà. Senza distinguerli, il film si fermava lì, e Play lo faceva
/// ripartire da zero.
///
/// [lastDrop] è il punto della caduta precedente: due volte nello stesso punto
/// vuol dire che il file finisce lì, qualunque durata dichiari.
StreamEnd streamEnd({
  required Duration position,
  required Duration duration,
  required bool isLocal,
  Duration? lastDrop,
}) {
  final known = duration > Duration.zero;
  if (known && duration - position <= const Duration(seconds: 30)) return StreamEnd.finished;
  final again =
      lastDrop != null && (position - lastDrop).abs() < const Duration(seconds: 5);
  if (!isLocal && !again) return StreamEnd.dropped;
  // Con la durata scritta male mancano pochi minuti, non mezzo film: lì è finito
  // (e non deve restare "lasciato a metà").
  return !known || position >= duration * 0.95 ? StreamEnd.finished : StreamEnd.truncated;
}

/// Cosa dire quando non si riparte più. [cut] = il video si interrompe a metà.
///
/// ⚠️ Mai il testo del motore: contiene l'indirizzo, cioè nome utente e
/// password della playlist.
String streamFailureText({
  required bool isLive,
  required bool isLocal,
  bool cut = false,
}) {
  if (isLocal) {
    return 'Il file scaricato ${cut ? 'è incompleto' : 'non si apre'}: '
        'eliminalo e scaricalo di nuovo.';
  }
  if (cut) return 'Il video si interrompe qui: il server non manda il resto. Riprova più tardi.';
  final what = isLive
      ? 'Questo canale non risponde. Provane un altro, oppure riprova fra poco'
      : 'Questo video non risponde. Riprova fra poco';
  return '$what: succede anche quando la playlist è aperta su '
      'un altro dispositivo.';
}
