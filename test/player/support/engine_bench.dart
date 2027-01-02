import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/ffi/ffi.dart';
// ignore: implementation_imports
import 'package:media_kit/generated/libmpv/bindings.dart' as generated;
import 'package:media_kit/media_kit.dart';

import 'package:broken_iptv/core/theme/app_theme.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/presentation/screens/player/player_controls.dart';
import 'package:broken_iptv/presentation/screens/player/player_screen.dart';

/// Banco del lettore: la schermata **vera** col motore **vero**, senza finestra
/// né suono, contro un pannello finto che si comporta male a comando.
///
/// ⚠️ Serve la libreria del motore, che si scarica compilando una volta l'app
/// per Windows. Dove manca (le prove automatiche su GitHub girano su Linux)
/// queste prove si saltano da sole.
final _library = File('build/windows/x64/libmpv/libmpv-2.dll');

late Directory dir;
late FakePanel panel;
late generated.MPV _mpv;
int? _handle;

/// Racchiude le prove di un file: prepara il motore, o le salta tutte.
void engineTests(String name, void Function() body) {
  if (!Platform.isWindows || !_library.existsSync()) {
    test(name, () {}, skip: 'manca il motore video: compila una volta per Windows');
    return;
  }
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  final binding =
      TestWidgetsFlutterBinding.instance as LiveTestWidgetsFlutterBinding;
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  // ⚠️ Solo in sviluppo, media_kit lascia un file col numero del processo. Se
  // Windows riusa quel numero, chi arriva dopo ci legge un indirizzo morto e cade.
  final leftover = File('${Directory.systemTemp.path}/'
      'com.alexmercerind.media_kit.NativeReferenceHolder.$pid');
  void forget() {
    if (leftover.existsSync()) leftover.deleteSync();
  }

  tearDownAll(forget);
  setUpAll(() async {
    forget();
    NativePlayer.test = true; // niente video, niente suono
    MediaKit.ensureInitialized(libmpv: _library.absolute.path);
    _mpv = generated.MPV(DynamicLibrary.open(_library.absolute.path));
    dir = Directory.systemTemp.createTempSync('broken_iptv_player');
    await StorageService.init(testPath: '${dir.path}/hive');
    _fakeVideoOutput(binding.defaultBinaryMessenger);
  });
  setUp(() async => panel = await FakePanel.start());
  tearDown(() => panel.stop());
  body();
}

/// La parte nativa che disegna i fotogrammi: qui risponde e basta.
void _fakeVideoOutput(TestDefaultBinaryMessenger messenger) {
  const channel = MethodChannel('com.alexmercerind/media_kit_video');
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method != 'VideoOutputManager.Create') return null;
    final handle = int.parse('${(call.arguments as Map)['handle']}');
    _handle = handle;
    _set('vo', 'null');
    Timer(const Duration(milliseconds: 5), () {
      messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall('VideoOutput.Resize', {
          'handle': handle,
          'id': 7,
          'rect': {'left': 0, 'top': 0, 'width': 16, 'height': 16},
        })),
        (_) {},
      );
    });
    return null;
  });
}

/// Una proprietà del motore che la schermata sta usando adesso.
String? engine(String property) {
  final handle = _handle;
  if (handle == null) return null;
  final name = property.toNativeUtf8();
  final value = _mpv.mpv_get_property_string(Pointer.fromAddress(handle), name.cast());
  calloc.free(name);
  if (value == nullptr) return null;
  final text = value.cast<Utf8>().toDartString();
  _mpv.mpv_free(value.cast());
  return text;
}

void _set(String property, String value) {
  final n = property.toNativeUtf8(), v = value.toNativeUtf8();
  _mpv.mpv_set_property_string(Pointer.fromAddress(_handle!), n.cast(), v.cast());
  calloc.free(n);
  calloc.free(v);
}

/// Il secondo a cui è il motore, -1 se non ha niente aperto.
double get engineTime => double.tryParse(engine('time-pos') ?? '') ?? -1;

/// Il punto che si legge sulla barra (film e serie).
Duration shownPosition(WidgetTester t) =>
    t.widget<SeekBar>(find.byType(SeekBar, skipOffstage: false)).position;

String shownText(WidgetTester t) =>
    [for (final w in t.widgetList<Text>(find.byType(Text))) w.data ?? ''].join(' | ');

bool shows(String text) => find.textContaining(text).evaluate().isNotEmpty;

Future<void> openPlayer(
  WidgetTester t,
  PlayerScreen screen, {
  ProviderContainer? container,
}) =>
    t.pumpWidget(UncontrolledProviderScope(
      container: container ?? (_container = ProviderContainer()),
      child: MaterialApp(theme: AppTheme.dark, home: screen),
    ));

ProviderContainer? _container;

/// Esce dal lettore e aspetta che il motore si chiuda.
Future<void> closePlayer(WidgetTester t, [ProviderContainer? container]) async {
  _handle = null;
  await t.pumpWidget(UncontrolledProviderScope(
    container: container ?? _container!,
    child: const MaterialApp(home: SizedBox()),
  ));
  await wait(t, 0.4);
  expect(t.takeException(), isNull);
}

Future<void> wait(WidgetTester t, double seconds) => until(t, () => false, seconds);

/// Aspetta [ok] al massimo [seconds] secondi.
Future<bool> until(WidgetTester t, bool Function() ok, double seconds) async {
  final end = DateTime.now().add(Duration(milliseconds: (seconds * 1000).round()));
  while (DateTime.now().isBefore(end)) {
    if (ok()) return true;
    await t.pump(const Duration(milliseconds: 50));
  }
  return ok();
}

/// Tasto Home, o TV spenta.
void leaveApp(WidgetTester t) {
  t.binding
    ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
    ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
    ..handleAppLifecycleStateChanged(AppLifecycleState.paused);
}

void returnToApp(WidgetTester t) {
  t.binding
    ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
    ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
    ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

/// Un pannello finto su questo PC, che manda i file di [dir] e si guasta a
/// comando.
class FakePanel {
  FakePanel._(this._server) {
    _server.listen((q) => _answer(q).catchError((_) {}));
  }

  static Future<FakePanel> start() async =>
      FakePanel._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final _open = <Socket>{};

  /// Il percorso di ogni collegamento ricevuto.
  final requests = <String>[];

  /// Risponde a tutti con questo codice d'errore.
  int? refuse;

  /// Permette di partire da metà e di spostarsi.
  bool seekable = true;

  /// Dopo questi byte tiene aperto il collegamento e non manda più niente.
  int? hangAfter;

  /// Dopo questi byte manda il resto piano piano, dieci volte più svelto di
  /// quanto si guarda: il collegamento resta aperto, come quelli veri.
  int? slowAfter;

  /// Un collegamento per volta: finché ce n'è uno aperto, gli altri li rifiuta.
  /// Quelli appena nati non contano, perché il motore ne apre più d'uno già per
  /// leggere l'indice.
  bool single = false;

  /// Quanti collegamenti ha rifiutato perché ce n'era già uno.
  int turnedAway = 0;
  final _since = <Socket, DateTime>{};

  /// [path] può avere cartelle davanti: conta l'ultimo pezzo.
  String url(String path) => 'http://127.0.0.1:${_server.port}/$path';

  Future<void> stop() async {
    for (final s in _open.toList()) {
      s.destroy();
    }
    _open.clear();
    await _server.close(force: true);
  }

  Future<void> _answer(HttpRequest q) async {
    requests.add(q.uri.path);
    final file = File('${dir.path}/${q.uri.pathSegments.last}');
    if (refuse != null || !file.existsSync()) {
      q.response.statusCode = refuse ?? 404;
      return q.response.close();
    }
    if (single &&
        _since.values.any((t) => DateTime.now().difference(t) > const Duration(seconds: 1))) {
      turnedAway++;
      q.response.statusCode = 403;
      return q.response.close();
    }
    final data = file.readAsBytesSync();
    final range = q.headers.value('range');
    final from = !seekable || range == null
        ? 0
        : int.parse(RegExp(r'bytes=(\d+)').firstMatch(range)![1]!);
    final head = !seekable
        ? '200 OK\r\n'
        : range == null
            ? '200 OK\r\nAccept-Ranges: bytes\r\n'
            : '206 Partial Content\r\nAccept-Ranges: bytes\r\n'
                'Content-Range: bytes $from-${data.length - 1}/${data.length}\r\n';
    final limit = hangAfter ?? slowAfter;
    final socket = await q.response.detachSocket(writeHeaders: false);
    _open.add(socket);
    if (single) {
      _since[socket] = DateTime.now();
      void gone([Object? _]) {
        _since.remove(socket);
        _open.remove(socket);
      }

      socket.listen((_) {}, onDone: gone, onError: gone);
    }
    socket
      ..add('HTTP/1.1 ${head}Content-Length: ${data.length - from}\r\n'
              'Connection: close\r\n\r\n'
          .codeUnits)
      ..add(data.sublist(from, limit == null ? null : (from + limit).clamp(from, data.length)));
    await socket.flush();
    if (slowAfter != null) {
      const piece = 8 << 10;
      for (var at = from + limit!; at < data.length && _open.contains(socket); at += piece) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        socket.add(data.sublist(at, (at + piece).clamp(at, data.length)));
        await socket.flush();
      }
    }
    if (hangAfter == null) await socket.close();
  }
}
