import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'core/fullscreen.dart';
import 'core/portable.dart';
import 'data/services/device_mode_service.dart';
import 'data/services/storage_service.dart';
import 'state/sync_providers.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  try {
    await Portable.init();
  } on FileSystemException {
    runApp(const _Notice(
      'In questa cartella non si può scrivere.\n\n'
      'Sposta la cartella di Broken IPTV sul desktop o su una chiavetta '
      'non protetta e riaprila.',
    ));
    return;
  }
  if (!await _openStorage()) return;

  // Ask the OS once whether this is a TV, and cache it: the focus policy needs
  // the answer synchronously while building, and it decides whether the device
  // picker comes up with a pre-focused card (Firestick: yes, a remote needs a
  // target) or with nothing lit (phone: a lit card looks already selected).
  DeviceModeService.detectedIsTv = await DeviceModeService().detectIsTv();

  // Android is fullscreen for good: no toggle anywhere, re-asserted on every
  // resume (see BrokenIptvApp).
  await applyAndroidImmersive();

  // Orientation is free everywhere on Android (portrait + landscape); only
  // the player pins landscape, see PlayerScreen.initState/dispose.

  // Owned here rather than by a plain ProviderScope so the Windows close hook
  // below can reach the providers (a window closing isn't a widget lifecycle
  // event, and by the time it fires there is no context left to read from).
  final container = ProviderContainer();

  if (Platform.isWindows) {
    await windowManager.ensureInitialized();
    const options = WindowOptions(
      title: 'Broken IPTV',
      minimumSize: Size(640, 420),
      titleBarStyle: TitleBarStyle.normal,
    );
    windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.show();
      await windowManager.focus();
    });
    // Closing the window is the desktop equivalent of Android's "app went to
    // background": the last chance to push pending favourites/progress.
    await windowManager.setPreventClose(true);
    windowManager.addListener(_SyncOnWindowClose(container));
  }

  runApp(UncontrolledProviderScope(
    container: container,
    child: const BrokenIptvApp(),
  ));
}

/// Apre i dati dell'app; se non ci riesce lo dice, e torna falso.
///
/// ⚠️ Su Windows chi li tiene è un'altra copia: aperta, o che si sta chiudendo
/// (prima finisce di sincronizzare). Riaprendo subito l'app non compariva
/// nessuna finestra, e il programma restava acceso di nascosto.
Future<bool> _openStorage() async {
  for (var attempt = 0;; attempt++) {
    try {
      await StorageService.init();
      return true;
    } on FileSystemException {
      if (!Platform.isWindows) {
        runApp(const _Notice(
          'Non riesco ad aprire i dati dell\'app.\n\n'
          'Forse la memoria è piena: libera un po\' di spazio e riaprila.',
        ));
        return false;
      }
      if (attempt == 0) runApp(const _Notice('Un momento…'));
      if (attempt == 25) {
        runApp(const _Notice(
          'Broken IPTV è già aperta in un\'altra finestra.\n\nChiudi pure questa.',
        ));
        return false;
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
  }
}

/// L'app non può partire: perché, e cosa fare.
class _Notice extends StatelessWidget {
  const _Notice(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 18),
              ),
            ),
          ),
        ),
      );
}

/// Uploads pending sync changes when the user closes the window, then really
/// closes it.
///
/// ⚠️ `setPreventClose(true)` means the window ONLY closes when
/// [WindowManager.destroy] is called — so every path through here must reach
/// it. Hence the timeout and the bare catch: a slow or broken backend can
/// delay the close by a few seconds at most, never block it.
class _SyncOnWindowClose with WindowListener {
  _SyncOnWindowClose(this._container);

  final ProviderContainer _container;
  bool _closing = false;

  @override
  void onWindowClose() async {
    if (_closing) return;
    _closing = true;
    try {
      await _container
          .read(syncProvider.notifier)
          .syncIfChanged(leaving: true)
          .timeout(const Duration(seconds: 4));
    } catch (_) {}
    // Dopo destroy() il processo finisce di colpo (windows/runner/main.cpp):
    // quello che non è su disco adesso è perso.
    try {
      await StorageService.flush().timeout(const Duration(seconds: 3));
    } catch (_) {}
    try {
      await windowManager.destroy();
    } catch (_) {
      // Never leave the guard latched on a failed destroy: the user would be
      // left with a window that ignores every further close.
      _closing = false;
      rethrow;
    }
  }
}
