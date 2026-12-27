/// Quante volte riprovare uno stream caduto, e quando ricominciare il conto.
///
/// ⚠️ "In riproduzione" non vuol dire niente: il player lo annuncia appena gli
/// si passa un indirizzo, prima di sapere se risponde. Azzerare il conto su
/// quell'annuncio faceva riprovare per sempre uno stream morto, senza mai
/// mostrare l'errore né provare l'altro formato. Qui conta solo il tempo che
/// **avanza davvero**.
class ReconnectPolicy {
  static const maxAttempts = 8;
  static const _stableAfter = Duration(seconds: 3);

  int _attempts = 0;
  Duration? _last;
  Duration _played = Duration.zero;

  int get attempts => _attempts;

  /// Ogni due tentativi si prova l'altro contenitore (.ts ↔ .m3u8).
  bool get tryOtherFormat => _attempts.isEven;

  /// L'attesa prima del prossimo tentativo, null quando è ora di arrendersi.
  Duration? next() {
    if (_attempts >= maxAttempts) return null;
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
    return true;
  }

  /// Altro contenuto: si riparte da zero.
  void reset() {
    _attempts = 0;
    _restartCount();
  }

  void _restartCount() {
    _last = null;
    _played = Duration.zero;
  }
}
