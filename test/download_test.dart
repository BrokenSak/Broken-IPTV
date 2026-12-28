import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/core/adult_pin.dart';
import 'package:broken_iptv/data/models/download_item.dart';
import 'package:broken_iptv/data/services/adult_memory.dart';
import 'package:broken_iptv/data/services/download_service.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/data/services/synced_settings.dart';
import 'package:broken_iptv/state/adult_lock_provider.dart';
import 'package:broken_iptv/state/downloads_providers.dart';

/// Fake downloader: no real network/filesystem. Simulates progress, can be
/// told to fail, and records how many transfers run at once (to prove the
/// queue is sequential).
class FakeDownloadService extends DownloadService {
  int active = 0;
  int maxActive = 0;
  final Set<String> failUrls = {};
  final List<String> deleted = [];

  /// Gli indirizzi chiesti, in ordine.
  final List<String> asked = [];

  /// Il codice con cui il pannello rifiuta, se rifiuta.
  int? refuse;

  @override
  Future<String> filePathFor(String key, String ext) async => '/tmp/$key.$ext';

  @override
  Future<void> download({
    required String url,
    required String savePath,
    required CancelToken cancelToken,
    required void Function(int received, int total) onProgress,
  }) async {
    active++;
    maxActive = max(maxActive, active);
    asked.add(url);
    try {
      if (refuse != null) throw _refused(refuse!);
      await Future<void>.delayed(const Duration(milliseconds: 2));
      onProgress(500, 1000);
      await Future<void>.delayed(const Duration(milliseconds: 2));
      onProgress(1000, 1000);
      if (failUrls.contains(url)) {
        throw DioException(requestOptions: RequestOptions(path: url));
      }
    } finally {
      active--;
    }
  }

  @override
  Future<void> deleteFile(String? path) async {
    if (path != null) deleted.add(path);
  }
}

DioException _refused(int code) {
  final request = RequestOptions(path: 'http://panel');
  return DioException.badResponse(
    statusCode: code,
    requestOptions: request,
    response: Response(requestOptions: request, statusCode: code),
  );
}

/// Scarica davvero, in una cartella di prova.
class _RealDownloads extends DownloadService {
  _RealDownloads(this.dir);

  final Directory dir;

  @override
  Future<Directory> downloadsDir() async => dir;
}

DownloadItem _vod(String id, {String? name}) => DownloadItem(
      key: DownloadItem.vodKey(id),
      type: DownloadType.vod,
      name: name ?? 'Film $id',
      remoteUrl: 'http://panel/movie/$id.mp4',
      containerExtension: 'mp4',
      createdAt: DateTime.now().millisecondsSinceEpoch,
      vodId: id,
    );

ProviderContainer _container(DownloadService fake) {
  final c = ProviderContainer(overrides: [
    downloadServiceProvider.overrideWithValue(fake),
  ]);
  addTearDown(c.dispose);
  return c;
}

/// Waits until [test] holds or the timeout elapses (downloads are async).
/// The queue is fire-and-forget, so there is no future to await; the deadline
/// is generous on purpose — a tighter one flaked when the whole suite ran in
/// parallel on a loaded machine.
/// Aspetta che [test] diventi vero, e **fallisce dicendo che è scaduto** se non
/// succede.
///
/// ⚠️ Prima scadeva in silenzio e il test proseguiva ad asserire su uno stato
/// incompleto: a macchina carica (durante una release, con le build in corso)
/// il risultato era un fallimento che indicava la cosa sbagliata. La coda è
/// fire-and-forget, non c'è un future da attendere: qui l'unica difesa è
/// un'attesa generosa e un messaggio onesto quando non basta.
Future<void> _until(
  bool Function() test, {
  Duration timeout = const Duration(seconds: 30),
  String cosa = 'la condizione attesa',
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!test()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('scaduti ${timeout.inSeconds}s aspettando: $cosa');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('broken_iptv_downloads_test');
    await StorageService.init(testPath: dir.path);
  });

  setUp(() async {
    await StorageService.downloadsBox.clear();
  });

  group('DownloadItem', () {
    test('round-trips through a map', () {
      final item = _vod('1').copyWith(status: DownloadStatus.completed, received: 5, total: 10);
      final back = DownloadItem.fromMap(item.toMap());
      expect(back.key, 'vod:1');
      expect(back.type, DownloadType.vod);
      expect(back.status, DownloadStatus.completed);
      expect(back.received, 5);
      expect(back.total, 10);
      expect(back.fraction, 0.5);
      expect(back.vodId, '1');
    });

    test('copyWith can clear the error while other fields keep theirs', () {
      final failed = _vod('1').copyWith(status: DownloadStatus.failed, error: 'boom', total: 10);
      final retried = failed.copyWith(status: DownloadStatus.queued, error: null);
      expect(retried.error, isNull);
      expect(retried.total, 10, reason: 'unspecified fields are preserved');

      final progressed = failed.copyWith(received: 3);
      expect(progressed.error, 'boom', reason: 'error kept when not passed');
    });

    test('episode key matches the watch-progress scheme', () {
      expect(DownloadItem.episodeKey('42', '7'), 'series:42:7');
    });
  });

  group('DownloadsNotifier', () {
    test('a queued item downloads and completes', () async {
      final fake = FakeDownloadService();
      final c = _container(fake);
      await c.read(downloadsProvider.notifier).enqueue(_vod('1'));

      await _until(() => c.read(downloadsProvider).any((d) => d.isCompleted));
      final item = c.read(downloadsProvider).single;
      expect(item.status, DownloadStatus.completed);
      expect(item.total, 1000, reason: 'final byte counts are pinned on completion');
      expect(item.filePath, '/tmp/vod:1.mp4');
    });

    test('multiple downloads run one at a time (sequential queue)', () async {
      final fake = FakeDownloadService();
      final c = _container(fake);
      final n = c.read(downloadsProvider.notifier);
      await n.enqueue(_vod('1'));
      await n.enqueue(_vod('2'));
      await n.enqueue(_vod('3'));

      await _until(
        () => c.read(downloadsProvider).where((d) => d.isCompleted).length == 3,
        cosa: 'tre scaricamenti completati',
      );
      expect(fake.maxActive, 1, reason: 'never more than one active transfer');
    });

    test('a failed download is marked failed and can be retried', () async {
      final fake = FakeDownloadService()..failUrls.add('http://panel/movie/1.mp4');
      final c = _container(fake);
      final n = c.read(downloadsProvider.notifier);
      await n.enqueue(_vod('1'));

      await _until(() => c.read(downloadsProvider).any(
          (d) => d.status == DownloadStatus.failed));
      expect(c.read(downloadsProvider).single.status, DownloadStatus.failed);

      // Now let it succeed on retry.
      fake.failUrls.clear();
      await n.retry('vod:1');
      await _until(() => c.read(downloadsProvider).any((d) => d.isCompleted));
      expect(c.read(downloadsProvider).single.status, DownloadStatus.completed);
    });

    test('remove deletes the entry and its file', () async {
      final fake = FakeDownloadService();
      final c = _container(fake);
      final n = c.read(downloadsProvider.notifier);
      await n.enqueue(_vod('1'));
      await _until(() => c.read(downloadsProvider).any((d) => d.isCompleted));

      await n.remove('vod:1');
      expect(c.read(downloadsProvider), isEmpty);
      expect(fake.deleted, contains('/tmp/vod:1.mp4'));
    });

    test('enqueue ignores an already-completed item', () async {
      final fake = FakeDownloadService();
      final c = _container(fake);
      final n = c.read(downloadsProvider.notifier);
      await n.enqueue(_vod('1'));
      await _until(() => c.read(downloadsProvider).any((d) => d.isCompleted));

      await n.enqueue(_vod('1'));
      expect(c.read(downloadsProvider).length, 1);
      expect(fake.maxActive, 1);
    });

    test('una stagione si scarica nell\'ordine delle puntate', () async {
      final fake = FakeDownloadService();
      final c = _container(fake);
      final n = c.read(downloadsProvider.notifier);
      for (var i = 1; i <= 6; i++) {
        await n.enqueue(_vod('$i'));
      }
      await _until(() => c.read(downloadsProvider).every((d) => d.isCompleted));
      expect(fake.asked, [for (var i = 1; i <= 6; i++) 'http://panel/movie/$i.mp4']);
    });

    test('se il pannello rifiuta, la fila si ferma e riparte con «Riprova»', () async {
      final fake = FakeDownloadService()..refuse = 458;
      final c = _container(fake);
      final n = c.read(downloadsProvider.notifier);
      for (final id in ['1', '2', '3']) {
        await n.enqueue(_vod(id));
      }
      await _until(() => n.byKey('vod:1')!.status == DownloadStatus.failed);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(fake.asked, hasLength(1), reason: 'una richiesta respinta, non tre');
      expect(n.byKey('vod:2')!.status, DownloadStatus.queued);
      expect(n.byKey('vod:1')!.error, contains('ha rifiutato'));

      fake.refuse = null;
      await n.retry('vod:1');
      await _until(() => c.read(downloadsProvider).every((d) => d.isCompleted));

      // Togliere quello che bloccava vale quanto riprovare.
      fake.refuse = 403;
      await n.enqueue(_vod('4'));
      await n.enqueue(_vod('5'));
      await _until(() => n.byKey('vod:4')!.status == DownloadStatus.failed);
      fake.refuse = null;
      await n.remove('vod:4');
      await _until(() => n.byKey('vod:5')!.isCompleted);
    });

    test('un film che non c\'è più non ferma gli altri', () async {
      final fake = FakeDownloadService()..refuse = 404;
      final c = _container(fake);
      final n = c.read(downloadsProvider.notifier);
      await n.enqueue(_vod('1'));
      await n.enqueue(_vod('2'));
      await _until(
          () => c.read(downloadsProvider).every((d) => d.status == DownloadStatus.failed));
      expect(fake.asked, hasLength(2));
    });

    test('chiudere l\'app a metà non fa errori', () async {
      final fake = FakeDownloadService();
      final c = ProviderContainer(
          overrides: [downloadServiceProvider.overrideWithValue(fake)]);
      await c.read(downloadsProvider.notifier).enqueue(_vod('1'));
      await _until(() => fake.active == 1);
      c.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(fake.active, 0);
    });

    test('col PIN chiuso quelli per adulti non si vedono', () async {
      SyncedSettings.put(SyncedSettings.adultPin, hashPin('1234'));
      addTearDown(() => SyncedSettings.remove(SyncedSettings.adultPin));
      final box = StorageService.downloadsBox;
      DownloadItem done(String id, {bool? adult}) =>
          _vod(id).copyWith(status: DownloadStatus.completed, adult: adult);
      for (final d in [done('1', adult: true), done('2', adult: false), done('3'), done('4')]) {
        await box.put(d.key, d.toMap());
      }
      // Scaricato prima che si segnasse, ma visto: lo ricorda la cronologia.
      AdultMemory.annota('', AdultMemory.vod, '4', true);

      final c = _container(FakeDownloadService());
      List<String?> shown() =>
          [for (final d in c.read(visibleDownloadsProvider).items) d.vodId]..sort();
      expect(shown(), ['2', '3']);
      expect(c.read(visibleDownloadsProvider).hidden, 2);
      expect(c.read(adultLockProvider.notifier).unlock('1234'), isTrue);
      expect(shown(), ['1', '2', '3', '4']);
    });

    test('interrupted downloads load back as failed (not stuck downloading)', () async {
      // Simulate a leftover "downloading" row from a killed app run.
      await StorageService.downloadsBox.put('vod:9', _vod('9')
          .copyWith(status: DownloadStatus.downloading, total: 100, received: 40)
          .toMap());

      final fake = FakeDownloadService();
      final c = _container(fake);
      final loaded = c.read(downloadsProvider).single;
      expect(loaded.status, DownloadStatus.failed);
      expect(loaded.error, 'Interrotto');
    });
  });

  test('il motivo in parole, senza indirizzi', () {
    final request = RequestOptions(path: 'http://panel/movie/U/P/1.mp4');
    for (final code in [28, 112]) {
      final full = DioException(
        requestOptions: request,
        error: FileSystemException('write failed', '/x', OSError('', code)),
      );
      expect(downloadFailure(full).text, contains('abbastanza spazio'));
    }
    expect(downloadFailure(_refused(404)).text, contains('non ha più'));
    expect(downloadFailure(_refused(509)).text, contains('ha rifiutato'));
    final offline = DioException.connectionError(
        requestOptions: request, reason: 'http://panel/movie/U/P/1.mp4');
    expect(downloadFailure(offline).text, contains('controlla la connessione'));
    expect(downloadFailure(offline).text, isNot(contains('panel')));
  });

  group('con un server vero', () {
    late HttpServer server;
    late Directory dir;
    late ProviderContainer c;
    late DownloadsNotifier n;
    final agents = <String?>[];

    setUp(() async {
      agents.clear();
      dir = Directory.systemTemp.createTempSync('broken_iptv_files');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((q) async {
        agents.add(q.headers.value('user-agent'));
        final response = q.response;
        try {
          if (q.uri.path == '/scaduta') {
            response.headers.contentType = ContentType.html;
            response.write('<html>Abbonamento scaduto</html>');
          } else {
            response.contentLength = 4000000;
            for (var i = 0; i < 40; i++) {
              response.add(Uint8List(100000));
              await response.flush();
              if (q.uri.path == '/lento') {
                await Future<void>.delayed(const Duration(milliseconds: 20));
              }
            }
          }
          await response.close();
        } catch (_) {
          // Chi scaricava ha chiuso.
        }
      });
      c = _container(_RealDownloads(dir));
      n = c.read(downloadsProvider.notifier);
    });
    tearDown(() async {
      c.dispose();
      await server.close(force: true);
      dir.deleteSync(recursive: true);
    });

    // Con la rete finta dei test ogni richiesta risponderebbe 400.
    Future<T> online<T>(Future<T> Function() body) =>
        HttpOverrides.runWithHttpOverrides(body, _RealNetwork());

    DownloadItem at(String path) => DownloadItem(
          key: DownloadItem.vodKey(path),
          type: DownloadType.vod,
          name: path,
          remoteUrl: 'http://127.0.0.1:${server.port}/$path',
          containerExtension: 'mkv',
          createdAt: 1,
        );

    test('scarica tutto, con le intestazioni della lista M3U', () => online(() async {
          await n.enqueue(at('film|User-Agent=Lettore/1.0'));
          await _until(() => c.read(downloadsProvider).single.isCompleted);
          final done = c.read(downloadsProvider).single;
          expect(File(done.filePath!).lengthSync(), 4000000);
          expect(done.total, 4000000);
          expect(agents, ['Lettore/1.0']);
        }));

    test('annullare a metà non lascia pezzi', () => online(() async {
          await n.enqueue(at('lento'));
          await _until(() => dir.listSync().isNotEmpty);
          await Future<void>.delayed(const Duration(milliseconds: 100));
          await n.remove(at('lento').key);
          expect(c.read(downloadsProvider), isEmpty);
          await _until(() => dir.listSync().isEmpty, cosa: 'la cartella vuota');
        }));

    test('una paginetta al posto del film non è un film', () => online(() async {
          await n.enqueue(at('scaduta'));
          await _until(() => c.read(downloadsProvider).single.status == DownloadStatus.failed);
          expect(c.read(downloadsProvider).single.error, contains('ha rifiutato'));
          expect(dir.listSync(), isEmpty);
        }));
  });
}

class _RealNetwork extends HttpOverrides {}
