import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/fullscreen.dart';
import 'core/pip.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'state/adult_lock_provider.dart';
import 'state/favorites_providers.dart';
import 'state/player_settings_providers.dart';
import 'state/profile_providers.dart';
import 'state/sync_providers.dart';
import 'state/update_providers.dart';
import 'state/watch_progress_providers.dart';

class BrokenIptvApp extends ConsumerStatefulWidget {
  const BrokenIptvApp({super.key});

  @override
  ConsumerState<BrokenIptvApp> createState() => _BrokenIptvAppState();
}

class _BrokenIptvAppState extends ConsumerState<BrokenIptvApp> {
  AppLifecycleListener? _lifecycle;

  /// Un'app lasciata aperta non "rientra" mai: senza questo la TV accesa non
  /// vedrebbe ciò che fai sul telefono.
  Timer? _syncPoll;
  static const _syncPollInterval = Duration(minutes: 2);

  /// When the update check last ran, so coming back to the front doesn't
  /// re-fetch on every window focus (desktop reports one per focus change).
  DateTime _lastUpdateCheck = DateTime.now();
  static const _updateRecheckInterval = Duration(minutes: 30);

  @override
  void initState() {
    super.initState();
    // Android fullscreen is permanent: the system puts the bars back after an
    // app switch (and sometimes after dialogs/keyboard), so re-assert it on
    // every resume — there is no way to turn it off.
    // The same listener carries the sync's upload trigger: going to the
    // background is the one moment we know the user isn't mid-action.
    // Registered on every platform (not just Android) because the update
    // re-check below matters just as much on the desktop.
    _lifecycle = AppLifecycleListener(
      onResume: _onResume,
      // Su Windows la finestra ridotta a icona è "nascosta", mai "in pausa".
      onHide: () {
        // Con la scheda di un titolo per adulti aperta, richiudere il gruppo
        // non basta.
        if (ref.read(adultLockProvider).unlocked) appRouter.go('/home');
        ref.read(adultLockProvider.notifier).lock();
      },
      onPause: () =>
          unawaited(ref.read(syncProvider.notifier).syncIfChanged(leaving: true)),
    );
    PipService.instance.addClosedListener(_onClosed);
    _syncPoll = Timer.periodic(_syncPollInterval, (_) {
      final shown = WidgetsBinding.instance.lifecycleState;
      if (shown != null && shown != AppLifecycleState.resumed) return;
      unawaited(ref.read(syncProvider.notifier).syncOnResume());
    });
    void changed(Object? _, Object? _) => ref.read(syncProvider.notifier).touched();
    ref.listenManual(favoritesProvider, changed);
    ref.listenManual(watchProgressProvider, changed);
    ref.listenManual(
        playerSettingsProvider.select(
            (s) => (s.aspect, s.subtitlesEnabled, s.skipSeconds, s.subtitleLanguage)),
        changed);
    ref.listenManual(adultLockProvider.select((l) => l.hasPin), changed);
    ref.listenManual(profilesProvider, (before, now) {
      changed(before, now);
      _followPlaylists(hadAny: before?.isNotEmpty ?? false, hasAny: now.isNotEmpty);
    });
    // Reconciliation at startup: pulls what the other devices did and pushes
    // anything a crash (or a swipe-kill) left unsent. No-op when sync is off.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(syncProvider.notifier).syncNow());
    });
  }

  /// La prima playlist è arrivata, o l'ultima è sparita, da un altro
  /// dispositivo: qui nessuno ha premuto niente che cambiasse schermata.
  void _followPlaylists({required bool hadAny, required bool hasAny}) {
    if (hadAny == hasAny) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // L'ultima pagina aperta: `uri` si ferma a quella sotto, e chi sta
      // scrivendo il modulo ne verrebbe buttato fuori.
      final at = appRouter.routerDelegate.currentConfiguration.last.matchedLocation;
      if (hasAny && at == '/profiles') appRouter.go('/home');
      if (!hasAny && !worksWithoutPlaylist(at)) appRouter.go('/profiles');
    });
  }

  /// Chiusa dall'utente, su Android: riaprendola deve sembrare appena avviata.
  void _onClosed() {
    _lastUpdateCheck = DateTime.fromMillisecondsSinceEpoch(0);
    appRouter.go('/home');
  }

  void _onResume() {
    if (Platform.isAndroid) applyAndroidImmersive();
    // The startup check is a one-shot, so an app left open never noticed a
    // release: a version published while it sat on the home screen only showed
    // up after a restart (reported — "non vedo aggiornamenti"). Re-check when
    // the app comes back to the front, rate-limited because on desktop this
    // fires on every window focus.
    if (DateTime.now().difference(_lastUpdateCheck) > _updateRecheckInterval) {
      _lastUpdateCheck = DateTime.now();
      ref.invalidate(updateCheckProvider);
    }
    // Quello che hai guardato sugli altri dispositivi deve comparire tornando
    // qui, non solo riavviando l'app. Il freno sta nel notifier.
    unawaited(ref.read(syncProvider.notifier).syncOnResume());
  }


  @override
  void dispose() {
    _lifecycle?.dispose();
    PipService.instance.removeClosedListener(_onClosed);
    _syncPoll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Broken IPTV',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark,
      darkTheme: AppTheme.dark,
      themeMode: ThemeMode.dark,
      routerConfig: appRouter,
      builder: (context, child) {
        // NB: the abstract background is applied per-screen (see app_router)
        // so each pushed page is opaque and fully covers the previous one
        // during transitions — no see-through flash.
        Widget content = child ?? const SizedBox.shrink();
        // On Windows we drive the UI with mouse + keyboard only: swallow the
        // arrow keys at the root so they never trigger focus traversal.
        // Text fields' own handlers sit nearer the focus and still win.
        if (Platform.isWindows) {
          content = Shortcuts(
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.arrowUp): DoNothingAndStopPropagationIntent(),
              SingleActivator(LogicalKeyboardKey.arrowDown): DoNothingAndStopPropagationIntent(),
              SingleActivator(LogicalKeyboardKey.arrowLeft): DoNothingAndStopPropagationIntent(),
              SingleActivator(LogicalKeyboardKey.arrowRight): DoNothingAndStopPropagationIntent(),
            },
            child: content,
          );
        } else if (Platform.isAndroid) {
          // TV/remote: tell the framework a directional pad drives navigation.
          // Without this a focused Slider (the player's seek bar) eats Up/Down
          // to nudge its value and TRAPS the D-pad on it — in directional mode
          // a Slider only takes Left/Right, so Up/Down move focus off it to the
          // buttons. Harmless on a touch phone (no arrow keys are ever sent).
          content = MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(navigationMode: NavigationMode.directional),
            child: content,
          );
        }
        return content;
      },
    );
  }
}
