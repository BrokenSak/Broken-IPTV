import 'dart:async';
import 'dart:io';
import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../core/reconnect_policy.dart';
import '../../../core/track_labels.dart';
import '../../../core/format.dart';
import '../../../core/fullscreen.dart';
import '../../../core/pip.dart';
import '../../../core/playback_activity.dart';
import '../../../data/models/series_item.dart';
import '../../../data/models/watch_progress.dart';
import '../../../data/services/m3u_parser.dart' show splitStreamUrl;
import '../../../data/services/seek_memory.dart';
import '../../../data/services/skip_times_service.dart';
import '../../../state/live_providers.dart';
import '../../../core/ui_mode.dart';
import 'channel_list_overlay.dart';
import 'episode_list_overlay.dart';
import 'player_controls.dart';
import 'player_keys.dart';
import 'series_prompts.dart';
import '../../../state/player_settings_providers.dart';
import '../../../state/series_providers.dart';
import '../../../state/skip_times_providers.dart';
import '../../../state/sync_providers.dart';
import '../../../state/watch_progress_providers.dart';
import '../../common/tv_focusable.dart';

/// Desktop-only software gain on top of the 0–100 UI volume: IPTV streams are
/// often encoded quiet, so UI 100% maps to mpv 150 (the UI keeps its normal
/// 0–100 scale). Android stays at 1.0 — volume belongs to the hardware keys.
final double _volumeBoost = Platform.isAndroid ? 1.0 : 1.5;

/// How far one press of ↑/↓ moves the 0–100 volume on Windows.
const double _volumeKeyStep = 5;

/// Quanto si aspetta un altro tasto prima di spostarsi davvero.
const _seekPause = Duration(milliseconds: 250);

/// Il tempo che serve a un pannello per accorgersi che il collegamento è libero.
const _reopenPause = Duration(milliseconds: 700);

/// Quanto il pulsante sul video si lascia toccare oltre il suo bordo.
const _floatingMargin = 14.0;

/// Quanto video tiene pronto il motore.
const _buffer = 32 << 20;

class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({
    super.key,
    this.streamUrl,
    this.isLive = false,
    this.streamId,
    this.channelName,
    this.seriesId,
    this.episodeId,
    this.episodeLabel,
    this.vodId,
    this.posterUrl,
    this.resumeMs = 0,
    this.progressUrl,
  });

  final String? streamUrl;

  /// What to record in "continua a guardare" instead of [streamUrl].
  ///
  /// Set only when playing a **downloaded file**: playback reads the local
  /// path, but that path means nothing on the phone's other devices (nor here
  /// once the download is deleted), so the resume point stores the streamable
  /// URL and syncs across devices like any other.
  final String? progressUrl;

  /// True for live TV channels: no seek bar, no speed, never stops.
  final bool isLive;

  /// Live channel id, used to show the current EPG program.
  final String? streamId;
  final String? channelName;

  /// Set only when playing a series episode; enables "next episode" + progress.
  final String? seriesId;
  final String? episodeId;
  final String? episodeLabel;

  /// Set only when playing a movie; enables progress tracking.
  final String? vodId;

  final String? posterUrl;
  final int resumeMs;

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  late final Player _player;
  late final VideoController _controller;
  final List<StreamSubscription> _subscriptions = [];

  String? _error;
  String? _title;
  String? _currentEpisodeId;
  String? _currentEpisodeLabel;
  String? _currentStreamId;
  String _currentUrl = '';

  /// URL to store in the resume point. Normally what is playing, but a
  /// downloaded file plays from disk and that path is meaningless elsewhere —
  /// there we save the stream URL so "continua a guardare" works on every
  /// device. Only while still on the item we were opened with: moving to the
  /// next episode makes [_currentUrl] the truth again.
  String get _resumeUrl {
    final override = widget.progressUrl;
    if (override != null && override.isNotEmpty && _currentUrl == widget.streamUrl) {
      return override;
    }
    return _currentUrl;
  }

  /// Title to store in the resume point — of what is playing *now*.
  ///
  /// ⚠️ This used to be `widget.channelName`, i.e. whatever the player was
  /// opened with, so every episode reached by auto-advance or by the episode
  /// list was filed under the previous episode's name. The user's saved data
  /// showed it plainly: S01E02 labelled "1. …S01E01", S01E04 labelled
  /// "3. …S01E03". [_title] already tracks the current media.
  String get _currentName => _title ?? widget.channelName ?? '';

  bool _controlsVisible = true;
  Timer? _hideTimer;

  /// La freccia del mouse sta ferma da un po' (solo Windows).
  ///
  /// Parte da "ferma": se nessuno tocca il mouse non c'è motivo di tenerla a
  /// video. Vedi [_mouseMosso] e `hidePointerOverVideo`.
  bool _mouseFermo = true;
  Timer? _mouseTimer;

  bool _playing = false;
  bool _buffering = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double _volume = 100;
  double _volumeBeforeMute = 100;
  double _rate = 1.0;
  bool _subtitlesOn = false;

  // Playback resilience: auto-reconnect with a ts↔m3u8 fallback for live.
  final _reconnect = ReconnectPolicy();
  bool _reconnecting = false;
  String _liveExt = 'ts';
  Timer? _retryTimer;
  int? _videoWidth;
  int? _videoHeight;

  /// True once the device has confirmed it can do Picture-in-Picture (phone
  /// only). Until then the PiP button stays hidden.
  bool _pipSupported = false;

  // Live channel-list overlay (zap without leaving the player).
  bool _channelListOpen = false;

  // Series episode-list overlay: switch episode / season without leaving the
  // player. The on-demand equivalent of the live channel list.
  bool _episodeListOpen = false;

  /// The control the D-pad lands on when the menu opens (play/pause, or the
  /// channel list button on live, which has no play/pause).
  final FocusNode _primaryControlNode = FocusNode(debugLabel: 'player.primary');

  /// The screen-wide key catcher. Owned here (rather than left to `Focus`)
  /// because it has to be re-claimed every time the controls go away — see
  /// [_claimRootFocus] and [PlayerRootFocus].
  final FocusNode _rootNode = FocusNode(debugLabel: 'player.root');

  /// The floating shortcut ("Prossimo episodio" / "Salta riassunto" / "Salta
  /// sigla" / "Ricomincia").
  /// Focused on TV as soon as it appears (with the controls down), so OK
  /// presses it.
  final FocusNode _floatingActionNode = FocusNode(debugLabel: 'player.floating');
  final _retryNode = FocusNode(debugLabel: 'player.retry');
  bool _floatingFocusRequested = false;

  /// Chi passa alla puntata dopo quando manca così poco l'ha vista.
  static const _watchedWindow = Duration(seconds: 90);

  /// La puntata di cui si chiedono i tempi: si sa solo quando il motore dice
  /// quanto dura il suo video.
  PlayedEpisode? _timed;

  /// "Ricomincia da capo": flashed for a few seconds right after a resume, so
  /// you can start over instead of continuing (playback resumes on its own).
  bool _showRestart = false;
  Timer? _restartTimer;

  // Audio tracks (multi-language). We try to auto-select Italian per media.
  List<AudioTrack> _audioTracks = const [];
  String? _currentAudioId;
  bool _autoAudioApplied = false;

  /// L'audio scelto a mano: vale anche dopo una caduta e all'episodio dopo.
  TrackInfo? _audioChoice;

  List<SubtitleTrack> _subtitleTracks = const [];
  String? _currentSubtitleId;
  bool _autoSubtitleApplied = false;
  bool _imageSubtitles = false;

  /// Ce ne sono di un formato che il motore non sa leggere.
  bool _unreadableSubtitles = false;

  /// Cresce a ogni apertura. Finché [_loading] è vero, posizione, durata, fine
  /// ed errori che arrivano sono ancora del video di **prima**: presi per
  /// buoni, l'episodio nuovo partiva dal minuto di quello vecchio.
  int _openings = 0;
  bool _loading = true;

  /// L'apertura in corso ha mostrato qualcosa, ed è anche andata avanti.
  bool _started = false;
  bool _progressed = false;

  /// Dove si è arrivati: da qui si riparte se lo stream cade, e questo finisce
  /// in "Continua a guardare". All'apertura è già il punto di ripresa, durante
  /// uno spostamento già quello d'arrivo.
  int _pointMs = 0;
  int _openedAtMs = 0;
  int _lastSavedMs = 0;

  /// Sotto questo punto non si salva. Alcuni server non permettono di partire
  /// da metà: il video ricomincia da zero, e dopo dieci secondi quello zero
  /// avrebbe preso il posto del punto vero.
  int _keepPointMs = 0;

  /// Quanto durava questo video l'ultima volta, o prima di una caduta.
  Duration _knownDuration = Duration.zero;

  /// [_duration] è zero finché il motore non annuncia quella del file appena
  /// aperto.
  Duration get _shownDuration =>
      _duration > Duration.zero ? _duration : _knownDuration;

  /// Quello che scorre non è il video: preso per buono, un film a metà
  /// risultava visto e perdeva il punto.
  bool get _isNotice => isPanelNotice(_duration, known: _knownDuration);

  /// La ripresa l'ha chiesta chi guarda: si offre "Ricomincia da capo".
  bool _offerRestart = false;

  /// È finito davvero: Play lo fa ricominciare.
  bool _ended = false;
  Duration? _lastDrop;

  /// Dove si sta andando, null se non c'è uno spostamento in corso.
  Duration? _seekTarget;
  DateTime? _seekSentAt;
  Timer? _seekTimer;

  /// Dove il video deve ripartire, dopo uno spostamento o una ripresa da metà.
  /// Null appena scorre davvero.
  Duration? _settling;

  /// [_settling] viene da uno spostamento, non da un'apertura.
  bool _settlingSeek = false;

  /// Il motore ha detto che uno spostamento è fallito.
  bool _seekFailed = false;

  /// L'ultima posizione detta dal motore.
  Duration? _heard;

  /// Il server tiene aperto il collegamento senza mandare più niente.
  Timer? _stallTimer;
  Duration? _stallPosition;
  int _stallTicks = 0;
  static const _stallCheck = Duration(seconds: 1);

  /// App in secondo piano. Solo Android: su Windows la finestra ridotta a icona
  /// non arriva a questo stato, e l'audio continua.
  bool _background = false;
  bool _reopenOnReturn = false;
  late final AppLifecycleListener _lifecycle;

  /// La tendina aperta (velocità, sottotitoli, audio, categorie), se c'è.
  MenuController? _openMenu;

  // Cached at init so the final save in dispose() never touches `ref` (using
  // `ref` during dispose can throw — which previously aborted teardown on
  // VOD/series and left audio playing).
  late final WatchProgressNotifier _watchProgress;

  /// Cached in initState (see [_watchProgress]) so closing the player can push
  /// the freshly saved progress without touching `ref` during dispose.
  late final SyncNotifier _sync;

  /// Hooks for the on-device integration tests (integration_test/), the only
  /// place this screen can actually run: it starts native libmpv in initState,
  /// so no widget test on the dev host has ever executed a line of it — which
  /// is precisely why its bugs kept surviving every audit.
  ///
  /// [currentPositionForTest] answers "is the video really playing?" — a black
  /// screen with a perfectly healthy widget tree is a failure mode that has
  /// shipped more than once.
  @visibleForTesting
  Duration get currentPositionForTest => _position;

  @visibleForTesting
  bool get controlsVisibleForTest => _controlsVisible;

  bool get _isSeries => widget.seriesId != null;
  bool get _isVod => widget.vodId != null;
  bool get _isLive => widget.isLive;

  /// Un file scaricato: niente rete, niente da ricollegare.
  bool get _isLocal => !_currentUrl.contains('://');

  /// Film e serie, dove di memoria ce n'è: in 32 MB ci stanno quaranta secondi, e
  /// saltare una sigla chiedeva quasi sempre un collegamento nuovo.
  bool get _roomy => !_isLive && !isTvMode();

  /// È caduto e fra poco si ricollega.
  bool get _waitingRetry => _retryTimer?.isActive ?? false;

  /// Sta andando: né in pausa, né finito, né in errore.
  bool get _running => _playing && !_ended && _error == null;

  @override
  void initState() {
    super.initState();
    // Tells the cross-device sync to keep off the network while a stream is
    // playing (see PlaybackActivity). Cleared in dispose().
    PlaybackActivity.active = true;
    // Only the player is landscape-only on Android: the rest of the app
    // rotates freely. Restored in dispose().
    _pinLandscape();
    final settings = ref.read(playerSettingsProvider);
    _subtitlesOn = settings.subtitlesEnabled;
    // On Android the volume is the system one, driven by the phone/remote
    // hardware keys: keep the software volume at 100 (a remembered low/zero
    // value would silently cap the hardware keys) and hide the in-app controls.
    _volume = Platform.isAndroid ? 100 : settings.volume;
    _volumeBeforeMute = _volume > 0 ? _volume : 100;
    _title = widget.channelName;
    _currentEpisodeId = widget.episodeId;
    _currentEpisodeLabel = widget.episodeLabel;
    _currentStreamId = widget.streamId;
    _pointMs = widget.resumeMs;
    _offerRestart = widget.resumeMs > 0;
    _watchProgress = ref.read(watchProgressProvider.notifier);
    _knownDuration = Duration(milliseconds: _stored?.durationMs ?? 0);
    // Cached for the same reason as _watchProgress: dispose() must not touch
    // `ref` (it can throw and abort teardown).
    _sync = ref.read(syncProvider.notifier);

    _player = Player(
      configuration: PlayerConfiguration(bufferSize: _roomy ? 2 * _buffer : _buffer),
    );
    _controller = VideoController(_player);
    // The desktop boost needs headroom above mpv's default `volume-max` of
    // 130: raise the ceiling to UI 100% × boost, then re-apply the remembered
    // volume — a set issued before the new ceiling landed would have been
    // clamped to the old one.
    final native = _player.platform;
    if (_roomy && native is NativePlayer) {
      // Quello già visto: il doppio serve solo in avanti.
      unawaited(native
          .setProperty('demuxer-max-back-bytes', '$_buffer')
          .catchError((_) {}));
    }
    if (!Platform.isAndroid && native is NativePlayer) {
      unawaited(native
          .setProperty('volume-max', (100 * _volumeBoost).round().toString())
          .then((_) {
        if (mounted) _applyVolume(_volume);
      }).catchError((_) {}));
    }
    // NB: no render/filter tweaking here. The upscaling feature (1.6.0→1.6.2)
    // was removed: its lavfi software filters black-screened live channels
    // against media_kit's hardware decoding (HANDOFF §7).

    _subscriptions.addAll([
      _player.stream.error.listen((message) {
        if (mounted && !_loading) _onStreamError(message);
      }),
      _player.stream.log.listen((line) {
        if (!mounted || !isSeekFailure(line.text)) return;
        _seekFailed = true;
        if (!_loading && _settling != null && _settlingSeek) _onStuck();
      }),
      _player.stream.completed.listen((completed) {
        if (mounted && !_loading && completed) unawaited(_onStreamEnd());
      }),
      _player.stream.buffering.listen((buffering) {
        if (mounted) setState(() => _buffering = buffering);
      }),
      _player.stream.width.listen((w) {
        if (mounted && w != _videoWidth) setState(() => _videoWidth = w);
      }),
      _player.stream.height.listen((h) {
        if (mounted && h != _videoHeight) setState(() => _videoHeight = h);
      }),
      _player.stream.playing.listen((playing) {
        if (!mounted) return;
        setState(() => _playing = playing);
        // Da fermo i comandi non si nascondono: ripartito, sì.
        if (playing && _controlsVisible) _scheduleHide();
      }),
      _player.stream.position.listen((position) {
        // In attesa di riprovare, è ancora del video caduto.
        if (mounted && !_loading && !_waitingRetry) _onPosition(position);
      }),
      _player.stream.duration.listen((duration) {
        if (!mounted || _loading) return;
        // Sulla diretta cresce di continuo e non si mostra: niente ridisegni.
        final changed = !_isLive && duration.inSeconds != _duration.inSeconds;
        _duration = duration;
        if (!_isLive && duration > _knownDuration) _knownDuration = duration;
        // La sua posizione può essere arrivata prima.
        if (_isNotice) _pointMs = _openedAtMs;
        _askSkipTimes();
        if (changed) setState(() {});
      }),
      _player.stream.volume.listen((volume) {
        // mpv reports the boosted value: bring it back to the 0–100 UI scale.
        final ui = (volume / _volumeBoost).clamp(0.0, 100.0);
        if (mounted) setState(() => _volume = ui);
      }),
      // New media resets track selection: re-apply the subtitle preference and
      // pick up the available audio tracks (auto-selecting Italian) each time
      // the track list changes.
      _player.stream.tracks.listen((tracks) {
        if (!mounted || _loading) return;
        if (!_subtitlesOn) _player.setSubtitleTrack(SubtitleTrack.no());
        final subtitles = tracks.subtitle.where((s) => s.id != 'auto' && s.id != 'no');
        setState(() {
          _subtitleTracks = subtitles
              .where((s) => !unreadableSubtitleCodecs.contains(s.codec))
              .toList();
          _unreadableSubtitles = subtitles.length > _subtitleTracks.length;
          _audioTracks = tracks.audio.where((a) => a.id != 'auto' && a.id != 'no').toList();
        });
        _drawImageSubtitles();
        _maybeApplySubtitle();
        _maybeApplyAudio();
      }),
      _player.stream.track.listen((track) {
        if (!mounted) return;
        setState(() {
          _currentAudioId = track.audio.id;
          _currentSubtitleId = track.subtitle.id;
        });
        _drawImageSubtitles();
      }),
    ]);

    final url = widget.streamUrl;
    if (url != null) {
      unawaited(_open(url));
    } else {
      _error = 'Nessun video da riprodurre.';
    }
    _scheduleHide();
    _stallTimer = Timer.periodic(_stallCheck, (_) => _checkStall());
    _lifecycle = AppLifecycleListener(
      // Prima che l'app si sospenda: lì parte la sincronizzazione, e su una TV
      // il processo può non tornare più.
      onHide: () => _maybeSaveProgress(force: true),
      onPause: _onBackground,
      onResume: _onReturn,
    );
    PipService.instance.addClosedListener(_onClosed);

    // Phone only: allow Picture-in-Picture while a video is playing — pressing
    // Home drops into a floating window instead of just backgrounding. Never on
    // TV. The listener strips the controls overlay in the tiny PiP window.
    // The button only appears once the device confirms it supports PiP, so it
    // can never be a control that silently does nothing.
    if (isPhoneMode()) {
      PipService.instance.addModeListener(_onPipModeChanged);
      PipService.instance.setAllowed(true);
      unawaited(PipService.instance.isSupported().then((ok) {
        if (mounted && ok) setState(() => _pipSupported = true);
      }));
    }

    // TV: the controls start visible, but the root Focus (autofocus) would
    // hold the focus with nothing highlighted and OK doing nothing until you
    // press an arrow. Land the focus on the main control right away, so the
    // ring shows and OK works from the first press.
    if (isTvMode()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Focus the main control (play/pause, or "Canali" on live). The
        // "Ricomincia"/"Prossimo episodio" floating shortcut, when shown, is a
        // step away with an arrow, or takes the focus itself once the controls
        // auto-hide.
        if (mounted && _controlsVisible) _primaryControlNode.requestFocus();
      });
    }
  }

  /// Shows the "Ricomincia da capo" shortcut, auto-hiding after 6s.
  void _flashRestart() {
    _restartTimer?.cancel();
    if (mounted) setState(() => _showRestart = true);
    _restartTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _showRestart = false);
    });
  }

  void _restartFromStart() {
    _restartTimer?.cancel();
    if (mounted) setState(() => _showRestart = false);
    _seekTo(Duration.zero);
  }

  /// Apre [url] da [_pointMs] (la diretta non ha un punto).
  Future<void> _open(String url, {bool play = true}) async {
    final opening = ++_openings;
    _cancelSeek();
    _currentUrl = url;
    _loading = true;
    _started = false;
    _progressed = false;
    _ended = false;
    _openedAtMs = _isLive ? 0 : _pointMs;
    _settling = _openedAtMs > 0 ? Duration(milliseconds: _openedAtMs) : null;
    _settlingSeek = false;
    _seekFailed = false;
    _heard = null;
    _duration = Duration.zero;
    _stallTicks = 0;
    _autoAudioApplied = false;
    _autoSubtitleApplied = false;
    _restartTimer?.cancel();
    setState(() {
      _error = null;
      _buffering = true;
      _showRestart = false;
      _position = Duration(milliseconds: _openedAtMs);
    });
    final (address, headers) =
        _isLocal ? (url, const <String, String>{}) : splitStreamUrl(url);
    final opened = _player.open(Media(
      address,
      httpHeaders: headers.isEmpty ? null : headers,
      // Partire da zero e spostarsi dopo erano due collegamenti al pannello, e
      // in mezzo una posizione falsa che poteva finire salvata.
      start: _openedAtMs > 0 ? Duration(milliseconds: _openedAtMs) : null,
    ), play: play);
    _player.setRate(_rate);
    // Apply the remembered volume to the new media.
    _applyVolume(_volume);
    if (!_subtitlesOn) _player.setSubtitleTrack(SubtitleTrack.no());
    await opened;
    if (mounted && opening == _openings) _loading = false;
  }

  void _onPosition(Duration position) {
    final ms = position.inMilliseconds;
    if (!_started) _onStarted(ms);
    final step = position - (_heard ?? position);
    _heard = position;
    final target = _seekTarget;
    if (target != null) {
      // Finché lo spostamento non è arrivato, queste sono le posizioni di prima.
      final sent = _seekSentAt;
      if (sent == null) return;
      final arrived = (position - target).abs() < const Duration(seconds: 2);
      if (!arrived && DateTime.now().difference(sent) < const Duration(seconds: 3)) return;
      if (arrived) _keepPointMs = 0;
      _cancelSeek();
    }
    if (_settling != null) {
      // Il motore dice «sono arrivato» prima di avere il video, e se il server lo
      // rifiuta può perfino dire di essere alla fine. Conta solo se scorre.
      if (step <= Duration.zero || step > const Duration(seconds: 1)) return;
      _settling = null;
    }
    if ((ms - _openedAtMs).abs() > 1500) _progressed = true;
    if (!_isNotice) {
      if (_reconnect.advanced(position)) _lastDrop = null;
      if (ms > 0) _pointMs = ms;
    }
    // Il motore ne manda una per fotogramma: a schermo cambia ogni secondo, e
    // sulla diretta mai.
    final changed = !_isLive && position.inSeconds != _position.inSeconds;
    _position = position;
    if (changed) setState(() {});
    _maybeSaveProgress();
  }

  /// La prima posizione di un'apertura: si vede qualcosa.
  void _onStarted(int ms) {
    _started = true;
    if (_reconnecting) setState(() => _reconnecting = false);
    if (_openedAtMs < kMinResumeMs || _isNotice) return;
    if (ms < 5000) {
      // Dopo una caduta si riapre da più indietro: vale sempre il punto vero.
      _keepPointMs = max(_keepPointMs, _openedAtMs);
      _say('Questo video non si può riprendere da metà: riparte dall\'inizio.');
    } else if (_offerRestart) {
      _flashRestart();
    }
    _offerRestart = false;
  }

  void _onStreamError(String message) {
    if (isSeekRefused(message)) {
      // All'apertura se ne accorge [_onStarted], dal punto da cui parte.
      if (_started && _seekTarget != null) {
        _cancelSeek();
        _say('Questo video non permette di andare avanti e indietro.');
      }
      return;
    }
    // Partito il video, un errore non è una caduta: se si ferma davvero il
    // motore lo annuncia come fine del flusso.
    if (_started || isHarmlessStreamError(message)) return;
    _onDrop();
  }

  Future<void> _onStreamEnd() async {
    if (_isLive) {
      _onDrop();
      return;
    }
    if (_duration == Duration.zero) {
      // Un filmato finito all'istante: quanto dura si sa un attimo dopo.
      final opening = _openings;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (!mounted || opening != _openings) return;
    }
    if (_isNotice) {
      // Aprendo da metà finisce subito, e il collegamento può liberarsi fra
      // poco. Dall'inizio invece si è visto, e ripeterlo non serve.
      _openedAtMs > _duration.inMilliseconds
          ? _onDrop()
          : _fail(streamFailureText(isLive: false, isLocal: _isLocal));
      return;
    }
    final position = Duration(milliseconds: _pointMs);
    if (_settling != null &&
        _settlingSeek &&
        !_isLocal &&
        _duration - position > const Duration(seconds: 30)) {
      // Non è la fine: il server ha rifiutato lo spostamento.
      _onStuck();
      return;
    }
    switch (streamEnd(
      position: position,
      duration: _duration,
      isLocal: _isLocal,
      lastDrop: _lastDrop,
    )) {
      case StreamEnd.dropped:
        _lastDrop = position;
        _onDrop();
      case StreamEnd.truncated:
        _fail(streamFailureText(isLive: false, isLocal: _isLocal, cut: true));
      case StreamEnd.finished:
        // Il punto salvato sta oltre la fine di questo file.
        if (_openedAtMs > 0 &&
            _lastDrop == null &&
            (!_progressed || _openedAtMs > _duration.inMilliseconds)) {
          _pointMs = 0;
          unawaited(_open(_currentUrl));
          return;
        }
        setState(() => _ended = true);
        _maybeSaveProgress(force: true);
        // Sulle serie resta «Prossimo episodio», a un tasto di distanza.
        if (!_nextEpisodeDue) _poke();
    }
  }

  /// Auto-reconnect a dropped stream a few times before giving up. For live we
  /// also alternate the container (.ts ↔ .m3u8) as a format fallback, since a
  /// panel may only serve one of them reliably.
  void _onDrop() {
    // Una caduta sola produce più righe d'errore: valgono un tentativo.
    if (_waitingRetry) return;
    _maybeSaveProgress(force: true);
    if (_background) {
      _reopenOnReturn = true;
      return;
    }
    _release();
    // Un file che non si apre adesso non si apre nemmeno fra tre secondi.
    final delay = _isLocal ? null : _reconnect.next();
    if (delay == null) {
      _fail(streamFailureText(isLive: _isLive, isLocal: _isLocal));
      return;
    }
    setState(() {
      _error = null;
      _reconnecting = true;
      _buffering = true;
    });
    _retryTimer = Timer(delay, _reopen);
  }

  /// Lascia il collegamento. Molti pannelli ne concedono uno: finché il vecchio è
  /// aperto rifiutano il nuovo.
  void _release() {
    _openings++;
    _loading = true;
    unawaited(_player.stop());
  }

  /// È arrivato, ma il video non scorre.
  void _onStuck() {
    if (!_settlingSeek || _isLocal) {
      _onDrop();
      return;
    }
    // Una rete soltanto lenta non è un pannello che rifiuta.
    if (_seekFailed) SeekMemory.refused(_currentUrl);
    _reopenToSeek();
  }

  /// Si sposta come chi esce e rientra: lascia il collegamento, aspetta che il
  /// pannello se ne accorga, e riapre da [_pointMs].
  void _reopenToSeek() {
    final play = _playing || _ended;
    _cancelSeek();
    _release();
    setState(() {
      _ended = false;
      _buffering = true;
    });
    _retryTimer?.cancel();
    _retryTimer = Timer(_reopenPause, () {
      if (mounted) unawaited(_open(_currentUrl, play: play));
    });
  }

  void _fail(String text) {
    _cancelSeek();
    setState(() {
      _error = text;
      _reconnecting = false;
      _buffering = false;
    });
    if (!isTvMode()) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Con un elenco aperto il fuoco resta lì: da lì si cambia canale.
      if (mounted && _isTopRoute && !_channelListOpen && !_episodeListOpen) {
        _retryNode.requestFocus();
      }
    });
  }

  void _retryNow() {
    _retryTimer?.cancel();
    _reconnect.reset();
    _liveExt = 'ts';
    _lastDrop = null;
    setState(() => _reconnecting = true);
    _reopen();
    _controlsVisible ? _refocusPrimary() : _claimRootFocus();
  }

  /// Riapre quello che si stava guardando, dallo stesso punto.
  void _reopen() {
    if (!mounted) return;
    if (_isLive && _currentStreamId != null) {
      if (_reconnect.tryOtherFormat) _liveExt = _liveExt == 'ts' ? 'm3u8' : 'ts';
      final url = _liveUrl(_currentStreamId!, _liveExt);
      if (url != null && url.isNotEmpty) {
        unawaited(_open(url));
        return;
      }
    }
    unawaited(_open(_currentUrl));
  }

  /// Certi server tengono aperto il collegamento e smettono di mandare video
  /// senza che il motore se ne accorga: la rotella girava per sempre.
  void _checkStall() {
    final waiting = _running &&
        !_background &&
        !_waitingRetry &&
        (_seekTarget == null || _seekSentAt != null);
    if (!waiting || _position != _stallPosition) {
      _stallPosition = _position;
      _stallTicks = 0;
      return;
    }
    _stallTicks++;
    final settling = _settling != null && _started;
    final limit = Duration(
        seconds: switch (settling) {
      true when _seekFailed => 3,
      // Il motore può restare ad aspettare il collegamento di prima, muto, senza
      // nemmeno provare a spostarsi.
      true when _settlingSeek => 8,
      _ => _isLive && _started ? 20 : 30,
    });
    if (_stallCheck * _stallTicks < limit) return;
    _stallTicks = 0;
    settling ? _onStuck() : _onDrop();
  }

  void _onBackground() {
    _background = true;
    if (_waitingRetry) {
      _retryTimer!.cancel();
      _reopenOnReturn = true;
    }
    if (_isLive && _error == null) {
      // In pausa terrebbe occupato uno dei collegamenti concessi dal pannello,
      // e al ritorno sarebbe comunque una diretta vecchia.
      _reopenOnReturn = true;
      _openings++;
      _loading = true;
      unawaited(_player.stop());
    }
  }

  void _pinLandscape() {
    if (!Platform.isAndroid) return;
    unawaited(SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]));
  }

  /// L'app è stata chiusa (finestrella tolta, per esempio). Dart resta vivo e
  /// questa schermata se ne andrà solo alla prossima apertura: il collegamento va
  /// lasciato adesso.
  void _onClosed() {
    _maybeSaveProgress(force: true);
    _retryTimer?.cancel();
    _cancelSeek();
    _background = true;
    _reopenOnReturn = false;
    _release();
  }

  void _onReturn() {
    // Android può aver rifatto la schermata, che non sa com'era girata.
    _pinLandscape();
    if (!_background) return;
    _background = false;
    final reopen = _reopenOnReturn;
    _reopenOnReturn = false;
    // Dopo un fotogramma: se intanto l'app è tornata alla Home (gruppo adulti
    // richiuso), il lettore non c'è più.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted || _error != null) return;
        if (reopen) {
          _retryNow();
        } else if (!_isLive && !_playing) {
          _poke();
        }
      })
      ..ensureVisualUpdate();
  }

  void _say(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  String? _liveUrl(String streamId, String ext) {
    final source = ref.read(xtreamSessionProvider).value;
    return source?.liveStreamUrl(streamId, ext: ext);
  }

  void _switchChannel(String streamId, String name) {
    final url = _liveUrl(streamId, 'ts');
    if (url == null) return;
    setState(() {
      _channelListOpen = false;
      _currentStreamId = streamId;
      _title = name;
      _liveExt = 'ts';
      _reconnecting = false;
    });
    _retryTimer?.cancel();
    _reconnect.reset();
    _audioChoice = null;
    unawaited(_open(url));
    _poke();
    _refocusPrimary();
  }

  String? get _qualityLabel {
    final h = _videoHeight ?? 0;
    if (h <= 0) return null;
    if (h >= 2000) return '4K';
    if (h >= 1400) return '1440p';
    if (h >= 1000) return '1080p';
    if (h >= 700) return '720p';
    if (h >= 460) return '480p';
    return 'SD';
  }

  /// Quello che è già salvato per il video in corso.
  WatchProgress? get _stored => _isVod
      ? _watchProgress.forVod(widget.vodId!)
      : !_isSeries || _currentEpisodeId == null
          ? null
          : _watchProgress.forEpisode(widget.seriesId!, _currentEpisodeId!);

  /// [watched]: visto, anche se non è arrivato proprio in fondo (dai titoli di
  /// coda si è passati all'episodio dopo).
  void _maybeSaveProgress({bool force = false, bool watched = false}) {
    if (_isLive || (!_isVod && !_isSeries)) return;
    final dur = (watched ? _shownDuration : _duration).inMilliseconds;
    if (dur <= 0 || _isNotice) return;
    // Mai aperto prima e dura pochi secondi: non è il video, è un avviso del
    // server. Salvato, risulterebbe visto.
    if (dur < 60000 && _stored == null) return;
    final pos = watched || _ended ? dur : _pointMs;
    if (pos < _keepPointMs) return;
    // Throttle to roughly one write every 5 seconds.
    if (!force && (pos - _lastSavedMs).abs() < 5000) return;
    // ⚠️ THE bug behind "riprende sempre dall'inizio": every save used to
    // overwrite, and dispose() forces one — so opening a half-watched title and
    // backing out before playback reached the saved point (a slow panel, the
    // wrong film, a channel that won't start) stamped `positionMs ≈ 0` on top
    // of it.
    if (!shouldWriteProgress(positionMs: pos, existingPositionMs: _stored?.positionMs)) {
      return;
    }
    _lastSavedMs = pos;

    final progress = _isVod
        ? WatchProgress(
            kind: WatchKind.vod,
            vodId: widget.vodId,
            seriesId: null,
            episodeId: null,
            episodeLabel: null,
            name: _currentName,
            imageUrl: widget.posterUrl,
            url: _resumeUrl,
            positionMs: pos,
            durationMs: dur,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          )
        : WatchProgress(
            kind: WatchKind.series,
            vodId: null,
            seriesId: widget.seriesId,
            episodeId: _currentEpisodeId,
            episodeLabel: _currentEpisodeLabel,
            name: _currentName,
            imageUrl: widget.posterUrl,
            url: _resumeUrl,
            positionMs: pos,
            durationMs: dur,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          );
    _watchProgress.save(progress);
  }

  /// PiP started/ended: in the tiny window there's no room for the controls
  /// overlay or the channel list, so drop them on the way in.
  void _onPipModeChanged(bool inPip) {
    if (inPip && mounted) {
      _hideControls();
      if (_channelListOpen || _episodeListOpen) {
        setState(() {
          _channelListOpen = false;
          _episodeListOpen = false;
        });
      }
    }
  }

  /// Explicit PiP button. The system refuses when the per-app
  /// "Picture-in-picture" permission is off in Android Settings — say so
  /// instead of leaving the user pressing a dead button.
  Future<void> _enterPip() async {
    final ok = await PipService.instance.enter();
    if (!ok && mounted) {
      _say('Finestra mobile non disponibile: attivala in Impostazioni Android '
          '→ App → Broken IPTV → Picture-in-picture.');
    }
  }

  void _closeChannelList() {
    setState(() => _channelListOpen = false);
    _scheduleHide();
    _refocusPrimary();
  }

  void _closeEpisodeList() {
    setState(() => _episodeListOpen = false);
    _scheduleHide();
    _refocusPrimary();
  }

  /// After an overlay closes on TV, the node that had the focus is gone: land
  /// the D-pad back on the main control, or OK would have no target.
  void _refocusPrimary() {
    if (!isTvMode()) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _controlsVisible && _isTopRoute) {
        _primaryControlNode.requestFocus();
      }
    });
  }

  /// Il mouse si è mosso: la freccia torna, e riparte il conto per farla
  /// sparire di nuovo.
  ///
  /// ⚠️ Tocca **solo la freccia**. Non chiama `_poke()` e non apre i
  /// controlli: una `MouseRegion.onHover` che apriva la barra a ogni
  /// spostamento è il motivo per cui l'hover era stato bandito da questa
  /// schermata (32° giro), e quel divieto vale ancora per tutto il resto.
  void _mouseMosso() {
    _mouseTimer?.cancel();
    _mouseTimer = Timer(kPointerIdle, () {
      if (mounted && !_mouseFermo) setState(() => _mouseFermo = true);
    });
    // setState solo quando cambia davvero: `onHover` arriva a ogni pixel.
    if (_mouseFermo) setState(() => _mouseFermo = false);
  }

  @override
  void dispose() {
    PlaybackActivity.active = false;
    PipService.instance.setAllowed(false);
    PipService.instance.removeModeListener(_onPipModeChanged);
    PipService.instance.removeClosedListener(_onClosed);
    // Leaving the player: give rotation back to the system (empty list =
    // platform default, i.e. free rotation).
    if (Platform.isAndroid) {
      unawaited(SystemChrome.setPreferredOrientations(const []));
    }
    // Silence immediately, then tear the native player down defensively.
    // NB: the "audio keeps playing after exit" bug only ever showed on
    // VOD/series — for live, progress-save is skipped so the teardown always
    // ran; on VOD/series a throwing save could abort dispose *before* stop(),
    // leaving audio playing. So guard the save and never let it block teardown.
    final player = _player;
    player.setVolume(0);
    try {
      _maybeSaveProgress(force: true);
    } catch (_) {}
    // Push what we just saved. Closing the player is THE moment for it: the
    // resume point is final and the network is free again (during playback
    // PlaybackActivity vetoes every sync).
    //
    // ⚠️ Without this the progress only left the device at the app's NEXT
    // start: you finished an episode on the TV, opened the phone, and it
    // wasn't there — because the TV had never pushed. Pressing Home doesn't
    // help either, the background trigger is vetoed while the player is up
    // (and on the phone PiP keeps it up). Guarded like the save above: never
    // let it break teardown.
    try {
      unawaited(_sync.syncIfChanged());
    } catch (_) {}
    _lifecycle.dispose();
    _hideTimer?.cancel();
    _mouseTimer?.cancel();
    _retryTimer?.cancel();
    _restartTimer?.cancel();
    _seekTimer?.cancel();
    _stallTimer?.cancel();
    _primaryControlNode.dispose();
    _floatingActionNode.dispose();
    _retryNode.dispose();
    _rootNode.dispose();
    for (final s in _subscriptions) {
      s.cancel();
    }
    // stop() must fully apply before dispose(), otherwise audio can linger on
    // Windows. dispose() can't be async, so run the ordered teardown on the
    // captured instance after super.dispose().
    unawaited(() async {
      try {
        await player.stop();
      } catch (_) {}
      await player.dispose();
    }());
    super.dispose();
  }

  void _skip(int seconds) {
    _seekTo(Duration(seconds: _position.inSeconds + seconds));
    _poke();
  }

  /// A schermo si vede subito dove si arriva; il motore si sposta una volta
  /// sola, quando i tasti (o il dito sulla barra) si fermano. Ogni spostamento è
  /// un collegamento nuovo al pannello: tenendo premuta la freccia erano venti
  /// al secondo.
  void _seekTo(Duration target) {
    if (_isLive || _error != null) return;
    var to = target < Duration.zero ? Duration.zero : target;
    if (_shownDuration > Duration.zero && to > _shownDuration) to = _shownDuration;
    _cancelSeek();
    if (!_isNotice) _pointMs = to.inMilliseconds;
    setState(() {
      _seekTarget = to;
      _position = to;
    });
    _seekTimer = Timer(_seekPause, _sendSeek);
  }

  Future<void> _sendSeek() async {
    final to = _seekTarget;
    if (to == null || !mounted) return;
    // Sta ancora aprendo, o aspetta di ricollegarsi (allora riparte da
    // [_pointMs], che è già il punto nuovo).
    if (_loading || !_started || _waitingRetry) {
      _seekTimer = Timer(_seekPause, _sendSeek);
      return;
    }
    if (!_isLocal && SeekMemory.mustReopen(_currentUrl)) {
      final cached = await _isCached(to);
      // Intanto si può aver cambiato video, o punto.
      if (!mounted || _seekTarget != to || _loading || _waitingRetry) return;
      if (!cached) {
        _reopenToSeek();
        return;
      }
    }
    _settling = to;
    _settlingSeek = true;
    _seekFailed = false;
    _seekSentAt = DateTime.now();
    _player.seek(to);
    // A fine video il motore è in pausa: chi torna indietro vuole riguardare.
    if (_ended) {
      _ended = false;
      _player.play();
    }
  }

  Future<bool> _isCached(Duration to) async {
    final native = _player.platform;
    if (native is! NativePlayer) return false;
    try {
      return isCached(await native.getProperty('demuxer-cache-state'), to);
    } catch (_) {
      return false;
    }
  }

  void _cancelSeek() {
    _seekTimer?.cancel();
    _seekTarget = null;
    _seekSentAt = null;
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 5), () {
      // Keep controls (and the bottom-left "Canali"/"Episodi" button) visible
      // while a list overlay or a menu is open, and while paused (you want the
      // play button).
      if (mounted &&
          _playing &&
          !_channelListOpen &&
          !_episodeListOpen &&
          _openMenu == null) {
        _hideControls();
      }
    });
  }

  /// Una tendina si è aperta (col suo comando) o chiusa (null).
  void _onMenu(MenuController? menu) {
    _openMenu = menu;
    if (menu == null && mounted) _scheduleHide();
  }

  void _hideControls() {
    _hideTimer?.cancel();
    _openMenu?.close();
    // Chiusi i controlli, il pulsante sul video torna a prendersi il fuoco.
    _floatingFocusRequested = false;
    if (_controlsVisible) setState(() => _controlsVisible = false);
    _claimRootFocus();
  }

  /// Esc su Windows: chiude una cosa alla volta, mai il video.
  void _closeTopmost() {
    if (_openMenu != null) {
      _openMenu!.close();
    } else if (_channelListOpen) {
      _closeChannelList();
    } else if (_episodeListOpen) {
      _closeEpisodeList();
    } else if (ref.read(fullscreenProvider)) {
      unawaited(ref.read(fullscreenProvider.notifier).set(false));
    } else if (_controlsVisible) {
      _hideControls();
    }
  }

  /// Put the focus back on the screen-wide key catcher.
  ///
  /// ⚠️ Hiding the controls wraps them in `ExcludeFocus`, which takes the focus
  /// off whichever button had it. Flutter then parks it on the enclosing
  /// *scope* — an ancestor of [_rootNode], so key events stop bubbling through
  /// it and the player goes deaf: five seconds after the last press, OK no
  /// longer even reopened the menu. Nothing visible changes (the node draws
  /// nothing and is out of the traversal ring), it just keeps the remote alive.
  ///
  /// Not when a floating shortcut has the focus — "Prossimo episodio" is meant
  /// to be one press away with the menu down.
  /// Whether the player is still the screen on top.
  ///
  /// ⚠️ `mounted` is NOT enough: pushing Impostazioni (or anything else) from
  /// the player leaves the player mounted **underneath**. Its timers keep
  /// running, so five seconds later the auto-hide fired, called
  /// [_claimRootFocus] and the covered player took the focus back — leaving the
  /// screen ON TOP with nothing focused at all and a dead remote. Found on the
  /// Firestick: opening Impostazioni from the player, no arrow or OK did
  /// anything. Every focus request in here has to check this first.
  bool get _isTopRoute => ModalRoute.of(context)?.isCurrent ?? true;

  void _claimRootFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _controlsVisible || !_isTopRoute) return;
      if (_channelListOpen || _episodeListOpen) return;
      if (_floatingActionNode.hasFocus || _retryNode.hasFocus) return;
      if (!_rootNode.hasPrimaryFocus) _rootNode.requestFocus();
    });
  }

  void _showControls() {
    if (!_controlsVisible) {
      setState(() => _controlsVisible = true);
      // On TV, land the focus on the main control straight away: otherwise the
      // focus sits on the root node and OK would have no target (the ring is
      // also the "you are here" the remote needs). Not on phone/desktop, where
      // a focus ring appearing on a tap would just look odd.
      if (isTvMode()) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _controlsVisible && _isTopRoute) {
            _primaryControlNode.requestFocus();
          }
        });
      }
    }
    _scheduleHide();
  }

  void _poke() => _showControls();

  /// Screen tap: open the controls, tap again to close them.
  void _toggleControls() {
    if (_controlsVisible) {
      _hideControls();
    } else {
      _showControls();
    }
  }

  /// Executes the decision made by [playerKeyAction].
  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    final skip = ref.read(playerSettingsProvider).skipSeconds;
    switch (playerKeyAction(
      key: event.logicalKey,
      isKeyDown: event is KeyDownEvent,
      isRepeat: event is KeyRepeatEvent,
      controlsVisible: _controlsVisible,
      isDesktop: Platform.isWindows,
      isLive: _isLive,
    )) {
      case PlayerKeyAction.ignore:
        return KeyEventResult.ignored;
      case PlayerKeyAction.revealControls:
        _poke();
        return KeyEventResult.handled;
      case PlayerKeyAction.pokeAndPass:
        _poke();
        return KeyEventResult.ignored;
      case PlayerKeyAction.playPause:
        _togglePlayPause(); // pokes the controls itself
        return KeyEventResult.handled;
      case PlayerKeyAction.play:
        _running ? _poke() : _togglePlayPause();
        return KeyEventResult.handled;
      case PlayerKeyAction.pause:
        _running ? _togglePlayPause() : _poke();
        return KeyEventResult.handled;
      case PlayerKeyAction.seekForward:
        _skip(skip);
        return KeyEventResult.handled;
      case PlayerKeyAction.seekBackward:
        _skip(-skip);
        return KeyEventResult.handled;
      case PlayerKeyAction.volumeUp:
        _nudgeVolume(_volumeKeyStep);
        return KeyEventResult.handled;
      case PlayerKeyAction.volumeDown:
        _nudgeVolume(-_volumeKeyStep);
        return KeyEventResult.handled;
      case PlayerKeyAction.mute:
        _toggleMute();
        return KeyEventResult.handled;
      case PlayerKeyAction.fullscreen:
        unawaited(ref.read(fullscreenProvider.notifier).toggle());
        return KeyEventResult.handled;
      case PlayerKeyAction.escape:
        _closeTopmost();
        return KeyEventResult.handled;
    }
  }

  /// Windows ↑/↓: move the 0–100 volume by [delta] and remember it, exactly as
  /// dragging the slider does. The controls are poked so the slider and its
  /// percentage are on screen while the volume moves — otherwise a key press
  /// changes the sound with nothing to show for it.
  void _nudgeVolume(double delta) {
    final next = (_volume + delta).clamp(0.0, 100.0);
    if (next != _volume) {
      _applyVolume(next);
      // The player's volume stream echoes the value back, but a frame later:
      // set it here too so the slider tracks the key without lagging behind.
      setState(() => _volume = next);
      ref.read(playerSettingsProvider.notifier).setVolume(next);
    }
    _poke();
  }

  void _togglePlayPause() {
    if (_error != null || _waitingRetry) {
      _retryNow();
    } else if (_ended) {
      // ⚠️ Non `playOrPause`: a fine video riaprirebbe il file dal punto con cui
      // era stato aperto, non dall'inizio.
      _pointMs = 0;
      _offerRestart = false;
      unawaited(_open(_currentUrl));
    } else {
      _player.playOrPause();
    }
    _poke();
  }

  static TrackInfo _infoOf(SubtitleTrack t) =>
      (id: t.id, language: t.language, title: t.title);

  /// Subtitles on/off, picked from the controls-bar dropdown.
  void _setSubtitles(bool on) {
    setState(() => _subtitlesOn = on);
    _player.setSubtitleTrack(on ? SubtitleTrack.auto() : SubtitleTrack.no());
    if (on && _started && _subtitleTracks.isEmpty) {
      _say(_unreadableSubtitles
          ? 'I sottotitoli di questo video sono in un formato che non si può leggere.'
          : 'Questo video non ha sottotitoli.');
    }
    _poke();
  }

  /// Una traccia precisa: la lingua si ricorda per i prossimi video.
  void _selectSubtitle(String id) {
    final track = _subtitleTracks.where((t) => t.id == id).firstOrNull;
    if (track == null) return;
    _autoSubtitleApplied = true;
    setState(() {
      _subtitlesOn = true;
      _currentSubtitleId = id;
    });
    _player.setSubtitleTrack(track);
    final language = languageName(track.language);
    if (language != null) {
      ref.read(playerSettingsProvider.notifier).setSubtitleLanguage(language);
    }
    _poke();
  }

  /// Una volta per video, se i sottotitoli sono accesi: la lingua preferita.
  void _maybeApplySubtitle() {
    if (!_subtitlesOn || _autoSubtitleApplied || _subtitleTracks.isEmpty) return;
    _autoSubtitleApplied = true;
    // Prima quelli di testo: si leggono meglio e li scrive l'app.
    final ordered = [
      ..._subtitleTracks.where((t) => !_isImage(t)),
      ..._subtitleTracks.where(_isImage),
    ];
    final id = preferredSubtitle(
      ordered.map(_infoOf).toList(),
      ref.read(playerSettingsProvider).subtitleLanguage,
    );
    final track = _subtitleTracks.where((t) => t.id == id).firstOrNull;
    if (track != null) _player.setSubtitleTrack(track);
  }

  static bool _isImage(SubtitleTrack t) => imageSubtitleCodecs.contains(t.codec);

  /// ⚠️ I sottotitoli fatti di immagini (DVD, digitale terrestre) li può
  /// disegnare solo il motore, che di suo ha il disegno spento perché quelli di
  /// testo li scrive l'app: si sceglievano e non compariva niente.
  void _drawImageSubtitles() {
    // Con «auto» ha scelto il motore, e non dice quale.
    final chosen = _currentSubtitleId == 'auto'
        ? _subtitleTracks
        : _subtitleTracks.where((t) => t.id == _currentSubtitleId);
    final image = chosen.isNotEmpty && chosen.every(_isImage);
    if (image == _imageSubtitles) return;
    _imageSubtitles = image;
    final native = _player.platform;
    if (native is NativePlayer) {
      unawaited(native
          .setProperty('sub-visibility', image ? 'yes' : 'no')
          .catchError((_) {}));
    }
  }

  static TrackInfo _audioInfoOf(AudioTrack t) =>
      (id: t.id, language: t.language, title: t.title);

  void _selectAudio(AudioTrack track) {
    _audioChoice = _audioInfoOf(track);
    _player.setAudioTrack(track);
    setState(() => _currentAudioId = track.id);
    _poke();
  }

  /// Once per media: the track picked by hand, else the Italian one.
  void _maybeApplyAudio() {
    if (_autoAudioApplied || _audioTracks.isEmpty) return;
    _autoAudioApplied = true;
    final id =
        preferredAudio(_audioTracks.map(_audioInfoOf).toList(), chosen: _audioChoice);
    final track = _audioTracks.where((a) => a.id == id).firstOrNull;
    if (track == null) return;
    _player.setAudioTrack(track);
    setState(() => _currentAudioId = track.id);
  }

  /// Toggle Originale ↔ Riempi and persist it, so the choice is remembered
  /// (whether changed here or from Settings). The video reads the provider.
  void _toggleAspect() {
    final current = ref.read(playerSettingsProvider).aspect;
    final next =
        current == VideoAspect.fill ? VideoAspect.original : VideoAspect.fill;
    ref.read(playerSettingsProvider.notifier).setAspect(next);
    _poke();
  }

  /// Playback speed, picked from the controls-bar dropdown (kPlaybackSpeeds).
  void _setRate(double rate) {
    setState(() => _rate = rate);
    _player.setRate(rate);
    _poke();
  }

  /// Sends a 0–100 UI volume to the player, applying the desktop gain boost.
  void _applyVolume(double uiVolume) {
    _player.setVolume(uiVolume * _volumeBoost);
  }

  void _toggleMute() {
    if (_volume > 0) {
      _volumeBeforeMute = _volume;
      _applyVolume(0);
    } else {
      _applyVolume(_volumeBeforeMute > 0 ? _volumeBeforeMute : 100);
    }
    _poke();
  }

  Episode? _findNextEpisode() {
    final seriesId = widget.seriesId;
    if (seriesId == null) return null;
    return ref.read(seriesDetailProvider(seriesId)).value?.after(_currentEpisodeId);
  }

  /// Una volta per puntata: la durata annunciata può ritoccarsi strada facendo.
  void _askSkipTimes() {
    final seriesId = widget.seriesId, episodeId = _currentEpisodeId;
    if (seriesId == null || episodeId == null) return;
    if (_duration <= Duration.zero || _isNotice || _timed?.episodeId == episodeId) return;
    _timed = (seriesId: seriesId, episodeId: episodeId, video: _duration);
  }

  /// Riassunto, sigla e titoli di coda della puntata in corso, se si sanno.
  SkipTimes? get _skipTimes {
    final timed = _timed;
    if (timed == null || timed.episodeId != _currentEpisodeId) return null;
    return ref.read(skipTimesProvider(timed)).value;
  }

  /// Titoli di coda: è il momento di proporre l'episodio dopo.
  bool get _nextEpisodeDue => _nearEnd(credits: _skipTimes?.credits);

  bool _nearEnd({Duration? credits, Duration window = kCreditsWindow}) =>
      shouldShowNextEpisode(
        isSeries: _isSeries,
        isLive: _isLive,
        hasNextEpisode: _isSeries && _findNextEpisode() != null,
        position: _position,
        duration: _shownDuration,
        credits: credits,
        creditsWindow: window,
      );

  void _playNextEpisode() {
    final next = _findNextEpisode();
    // Su una puntata da venti minuti i titoli di coda cominciano al 93%: senza
    // segnarla vista restava "lasciata a metà" per sempre.
    if (next != null) {
      _playEpisode(next, watchedThis: _nextEpisodeDue || _nearEnd(window: _watchedWindow));
    }
  }

  /// Switches playback to [episode] in place — from the floating "Prossimo
  /// episodio" shortcut, the inline control, or the episode-list overlay.
  ///
  /// [resume] restores that episode's own saved position: the list may be
  /// re-opening a half-watched one, so it passes true; the automatic "next
  /// episode" at the end of one starts the following from the beginning.
  void _playEpisode(Episode episode, {bool resume = false, bool watchedThis = false}) {
    final repo = ref.read(seriesRepositoryProvider).value;
    if (repo == null) return;
    _maybeSaveProgress(force: true, watched: watchedThis);
    var point = 0;
    if (resume && widget.seriesId != null) {
      final p = _watchProgress.forEpisode(widget.seriesId!, episode.id);
      // Same rule as everywhere else: a finished episode is re-watched from
      // the start, not "resumed" to a point 4 seconds before the end.
      if (p != null && p.resumable) point = p.positionMs;
    }
    setState(() {
      _episodeListOpen = false;
      _currentEpisodeId = episode.id;
      _currentEpisodeLabel = '${episode.episodeNum}. ${episode.title}';
      _title = _currentEpisodeLabel;
      _lastSavedMs = 0;
      _pointMs = point;
      _keepPointMs = 0;
      _offerRestart = point > 0;
      _lastDrop = null;
      _reconnecting = false;
      _knownDuration = Duration(milliseconds: _stored?.durationMs ?? 0);
    });
    _retryTimer?.cancel();
    _reconnect.reset();
    unawaited(_open(repo.episodeUrl(episode.id, episode.containerExtension)));
    _poke();
    _refocusPrimary();
  }

  Widget _buildVideo(VideoAspect aspect) {
    switch (aspect) {
      case VideoAspect.original:
        // Keep the source aspect: letterbox where the video and screen shapes
        // differ, no distortion.
        return Video(controller: _controller, fit: BoxFit.contain, controls: NoVideoControls);
      case VideoAspect.fill:
        // "Riempi" = stretch to the screen in BOTH directions so it fills
        // edge to edge (no bars from a shape mismatch), at the cost of some
        // distortion.
        return Video(controller: _controller, fit: BoxFit.fill, controls: NoVideoControls);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Gli episodi possono arrivare a video già partito.
    if (_isSeries) {
      ref.watch(seriesDetailProvider(widget.seriesId!).select((d) => d.hasValue));
      if (_timed != null) ref.watch(skipTimesProvider(_timed!));
    }
    final hasNext = _isSeries && _findNextEpisode() != null;
    final aspect = ref.watch(playerSettingsProvider).aspect;

    // One floating shortcut at a time (bottom-right, over the video, independent
    // of the controls bar): "Prossimo episodio" over the end credits, "Ricomincia
    // da capo" just after a resume, "Salta riassunto" and "Salta sigla" over the
    // opening (see series_prompts). ⚠️ "Ricomincia" prima di quei due e mai dopo: il
    // pulsante è lo stesso, col fuoco addosso, e un OK di troppo ricomincerebbe la
    // puntata.
    final showNext = _nextEpisodeDue;
    final overlayOpen = _channelListOpen || _episodeListOpen;
    final showRestart = _showRestart && !showNext;
    final times = _skipTimes;
    final skip = showNext || showRestart
        ? null
        : skippableAt(_position, recap: times?.recap, intro: times?.intro);
    // No floating shortcut while a list overlay is open: it would be an extra
    // D-pad stop *outside* the panel, stranding the focus behind it.
    final showFloating = (showNext || showRestart || skip != null) && !overlayOpen;
    final onFloating = showNext
        ? _playNextEpisode
        : skip != null
            ? () => _seekTo(skip.to)
            : _restartFromStart;

    // Windows fullscreen: no arrow parked on top of the video. It reappears
    // with the controls (a click or any key brings them back).
    final hidePointer = hidePointerOverVideo(
      isDesktop: Platform.isWindows,
      isFullscreen: ref.watch(fullscreenProvider),
      uiVisible: _controlsVisible || overlayOpen,
      immobile: _mouseFermo,
    );

    // The inline "Prossimo episodio" control lives in the bar as a fallback for
    // whenever the floating one isn't up (i.e. not near the end) — otherwise
    // there's no way to jump to the next episode mid-play (user request).
    final showInlineNext = hasNext && !showNext;

    // On TV, auto-focus "Prossimo episodio" and the two "Salta" (one press each).
    // NOT "Ricomincia": auto-focusing it would mean that when the controls hide
    // after 5s, a stray OK restarts the video by mistake. The Ricomincia chip is
    // still reachable with an arrow / tap.
    if (isTvMode()) {
      final takesFocus = showNext || skip != null;
      if (takesFocus && !_floatingFocusRequested && !_controlsVisible) {
        _floatingFocusRequested = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_controlsVisible && _isTopRoute) {
            _floatingActionNode.requestFocus();
          }
        });
      } else if (!takesFocus) {
        _floatingFocusRequested = false;
        // The floating shortcut going away with the menu down would otherwise
        // leave the focus nowhere, deafening the player (see _claimRootFocus).
        if (!_controlsVisible) _claimRootFocus();
      }
    }

    return PopScope(
      // Back (TV remote / Android) peels one layer at a time: channel overlay,
      // then the controls — closing the menu is Back's job, since OK now
      // presses the focused button. Only with nothing open does it leave.
      canPop: !_channelListOpen && !_episodeListOpen && !_controlsVisible,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_openMenu != null) {
          _openMenu!.close();
          return;
        }
        if (_channelListOpen) {
          _closeChannelList();
          return;
        }
        if (_episodeListOpen) {
          _closeEpisodeList();
          return;
        }
        if (_controlsVisible) _hideControls();
      },
      child: Scaffold(
      backgroundColor: Colors.black,
      // PlayerRootFocus, not a bare Focus: it must stay OUT of the traversal
      // ring (see its doc) or the D-pad lands on this screen-sized node and
      // gets stuck, which is what made the top bar and the right-hand controls
      // unreachable on TV.
      body: PlayerRootFocus(
        focusNode: _rootNode,
        onKeyEvent: _handleKey,
        // ⚠️ Questa `MouseRegion` ascolta il movimento per una cosa sola: far
        // ricomparire la **freccia** (richiesta dell'utente: "se la freccia la
        // muovo devo vederla"). NON apre i controlli — la barra che si apriva
        // a ogni spostamento è il motivo per cui l'hover era stato bandito
        // (32° giro), e rendeva inutili i pulsanti flottanti. I controlli si
        // aprono ancora solo con un'azione esplicita: tocco, clic o OK.
        child: MouseRegion(
          cursor:
              hidePointer ? SystemMouseCursors.none : MouseCursor.defer,
          onHover: Platform.isWindows ? (_) => _mouseMosso() : null,
          child: Stack(
            children: [
              Positioned.fill(
                child: _error != null
                    ? const SizedBox.shrink()
                    : _buildVideo(aspect),
              ),
              // Opaque tap catcher above the video (media_kit's Video otherwise
              // swallows taps); it sits below the controls layer so buttons
              // still receive their taps when the controls are visible.
              // Tap = open the controls, tap again = close them.
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggleControls,
                ),
              ),
              if (_error != null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _error!,
                          style: const TextStyle(color: Colors.white),
                          textAlign: TextAlign.center,
                        ),
                        if (_currentUrl.isNotEmpty) ...[
                          const SizedBox(height: 18),
                          TvFocusable(
                            borderRadius: 14,
                            focusNode: _retryNode,
                            onTap: _retryNow,
                            child: ExcludeFocus(
                              child: ElevatedButton.icon(
                                onPressed: _retryNow,
                                icon: const Icon(Icons.refresh),
                                label: const Text('Riprova'),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              // Buffering / auto-reconnect indicator.
              if (_error == null && (_buffering || _reconnecting))
                Positioned.fill(
                  child: IgnorePointer(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 46, height: 46,
                            child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white),
                          ),
                          if (_reconnecting) ...[
                            const SizedBox(height: 14),
                            Text(
                              _reconnect.attempts == 0
                                  ? 'Riconnessione…'
                                  : 'Riconnessione… (tentativo ${_reconnect.attempts})',
                              style: const TextStyle(color: Colors.white, fontSize: 13),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              AnimatedOpacity(
                opacity: _controlsVisible ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: IgnorePointer(
                  ignoring: !_controlsVisible,
                  // Hidden controls must not keep the focus either: otherwise a
                  // D-pad press acts on an invisible button, and the root node
                  // never gets the key that should reveal the menu. Same while
                  // a list overlay is open: the D-pad must stay inside the
                  // panel, not wander onto the buttons behind it.
                  child: ExcludeFocus(
                    excluding: !_controlsVisible || overlayOpen,
                    // Chi sta toccando un comando non se lo vede sparire sotto il
                    // dito.
                    child: Listener(
                    onPointerDown: (_) => _scheduleHide(),
                    child: Column(
                    children: [
                      PlayerTopBar(
                        title: _title,
                        isLive: _isLive,
                        streamId: _currentStreamId,
                        qualityLabel: _qualityLabel,
                        onBack: () => context.pop(),
                        onPip: _pipSupported ? _enterPip : null,
                      ),
                      const Spacer(),
                      PlayerControlsPanel(
                        playing: _running || _waitingRetry,
                        isLive: _isLive,
                        channelListOpen: _channelListOpen,
                        onChannelList: _isLive
                            ? () => setState(() => _channelListOpen = !_channelListOpen)
                            : null,
                        episodeListOpen: _episodeListOpen,
                        onEpisodeList: _isSeries
                            ? () => setState(() => _episodeListOpen = !_episodeListOpen)
                            : null,
                        onNextEpisode: showInlineNext ? _playNextEpisode : null,
                        audioTracks: _audioTracks,
                        currentAudioId: _currentAudioId,
                        onSelectAudio: _selectAudio,
                        primaryFocusNode: _primaryControlNode,
                        onMenu: _onMenu,
                        showVolume: !Platform.isAndroid,
                        position: _position,
                        duration: _shownDuration,
                        volume: _volume,
                        rate: _rate,
                        subtitlesOn: _subtitlesOn,
                        aspect: aspect,
                        skipSeconds: ref.watch(playerSettingsProvider).skipSeconds,
                        formatDuration: formatHms,
                        onSkipBack: () => _skip(-ref.read(playerSettingsProvider).skipSeconds),
                        onSkipForward: () => _skip(ref.read(playerSettingsProvider).skipSeconds),
                        onPlayPause: _togglePlayPause,
                        onSeek: (d) {
                          _seekTo(d);
                          _poke();
                        },
                        onVolume: (v) {
                          _applyVolume(v);
                          ref.read(playerSettingsProvider.notifier).setVolume(v);
                          _poke();
                        },
                        onMute: _toggleMute,
                        onSubtitlesChanged: _setSubtitles,
                        subtitleTracks: _subtitleTracks.map(_infoOf).toList(),
                        currentSubtitleId: _currentSubtitleId,
                        onSelectSubtitle: _selectSubtitle,
                        onAspect: _toggleAspect,
                        onRate: _setRate,
                      ),
                    ],
                  ),
                  ),
                  ),
                ),
              ),
              // Floating shortcuts, above the controls layer and outside its
              // ExcludeFocus: they must stay usable with the menu down.
              if (showFloating)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut,
                  right: 20 - _floatingMargin,
                  // Sit clear of the controls box when it is up. ⚠️ Col dito
                  // sempre, comandi o no: scendeva di 110 punti proprio mentre lo
                  // si toccava, e quel tocco finiva nel vuoto.
                  bottom: (_controlsVisible || !isTvMode() ? 150 : 40) - _floatingMargin,
                  // Un dito è più largo del pulsante: vale anche il bordo.
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onFloating,
                    child: Padding(
                    padding: const EdgeInsets.all(_floatingMargin),
                    child: PlayerFloatingAction(
                    focusNode: _floatingActionNode,
                    icon: showNext
                        ? Icons.skip_next
                        : skip != null
                            ? Icons.fast_forward
                            : Icons.replay,
                    label: showNext
                        ? 'Prossimo episodio'
                        : skip?.label ?? 'Ricomincia da capo',
                    onPressed: onFloating,
                  ),
                  ),
                  ),
                ),
              // Live channel list overlay (zap without leaving the player).
              if (_channelListOpen)
                ChannelListOverlay(
                  currentStreamId: _currentStreamId,
                  onMenu: _onMenu,
                  onClose: _closeChannelList,
                  onSelect: _switchChannel,
                ),
              // Series episode list overlay (switch episode / season in place).
              if (_episodeListOpen && widget.seriesId != null)
                EpisodeListOverlay(
                  onMenu: _onMenu,
                  seriesId: widget.seriesId!,
                  currentEpisodeId: _currentEpisodeId,
                  fallbackImage: widget.posterUrl,
                  onClose: _closeEpisodeList,
                  onSelect: (e) => _playEpisode(e, resume: true),
                ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}
