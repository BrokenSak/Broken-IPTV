import 'dart:io';

import 'package:broken_iptv/core/portable.dart';
import 'package:broken_iptv/data/services/secure_credentials_service.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// La portatile esiste solo per Windows: altrove `Portable.init` non fa niente
/// (GitHub esegue le prove su Linux).
final soloWindows = Platform.isWindows ? false : 'la portatile esiste solo per Windows';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final sep = Platform.pathSeparator;
  final original = PathProviderPlatform.instance;
  late Directory folder;
  late String exe;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('broken_iptv_portatile');
    exe = '${folder.path}${sep}broken_iptv.exe';
  });

  tearDown(() async {
    await Portable.init(executable: '${folder.path}${sep}altrove${sep}x.exe');
    PathProviderPlatform.instance = original;
    try {
      folder.deleteSync(recursive: true);
    } catch (_) {}
  });

  void segnale() => File('${folder.path}$sep${Portable.markerName}').writeAsStringSync('');

  test('senza il file segnale resta la copia installata', () async {
    await Portable.init(executable: exe);
    expect(Portable.active, isFalse);
    expect(PathProviderPlatform.instance, same(original));
    expect(Directory('${folder.path}${sep}dati').existsSync(), isFalse);
  });

  test('con il segnale tutto finisce in dati', () async {
    segnale();
    await Portable.init(executable: exe);
    final data = '${folder.path}${sep}dati';
    expect(Portable.dataPath, data);
    expect((await getApplicationSupportDirectory()).path, data);
    expect((await getApplicationDocumentsDirectory()).path, data);
    expect((await getTemporaryDirectory()).path, '$data${sep}temp');
    expect((await getApplicationCacheDirectory()).path, '$data${sep}temp');
  }, skip: soloWindows);

  test('se non si può scrivere lo dice, non ripiega sui dati installati', () async {
    segnale();
    // Un file al posto della cartella: la scrittura fallisce di sicuro.
    File('${folder.path}${sep}dati').writeAsStringSync('');
    await expectLater(Portable.init(executable: exe), throwsA(isA<FileSystemException>()));
    expect(Portable.active, isFalse);
  }, skip: soloWindows);

  test('uno scaricamento segue la chiavetta che cambia lettera', () {
    expect(
      Portable.rebaseDownload(r'E:\Broken IPTV\dati\downloads\vod_1.mp4', 'F:${sep}app${sep}dati'),
      'F:${sep}app${sep}dati${sep}downloads${sep}vod_1.mp4',
    );
  });

  test('le password funzionano senza il deposito di Windows', () async {
    segnale();
    await Portable.init(executable: exe);
    await StorageService.init();
    final service = SecureCredentialsService(null);
    await service.savePassword('p', 'segreta');
    expect(await service.getPassword('p'), 'segreta');
    expect(File('${folder.path}${sep}dati${sep}credentials.hive').existsSync(), isTrue);
    await StorageService.profilesBox.close();
  }, skip: soloWindows);
}
