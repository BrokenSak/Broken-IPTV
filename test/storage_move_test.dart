import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/data/services/storage_service.dart';

/// Windows: i dati passano da Documenti (OneDrive) ad AppData.
void main() {
  late Directory from, to;
  String at(Directory d, String name) => '${d.path}${Platform.pathSeparator}$name';

  setUp(() async {
    from = await Directory.systemTemp.createTemp('documenti');
    to = await Directory.systemTemp.createTemp('appdata');
    addTearDown(() async {
      await from.delete(recursive: true);
      await to.delete(recursive: true);
    });
  });

  test('sposta solo i nostri file, una volta', () async {
    await File(at(from, 'profiles.hive')).writeAsString('playlist');
    await File(at(from, 'profiles.lock')).create();
    await File(at(from, 'tesi.docx')).writeAsString('altro');

    await StorageService.moveBoxes(from: from.path, to: to.path);
    expect(await File(at(to, 'profiles.hive')).readAsString(), 'playlist');
    expect(from.listSync().map((f) => f.uri.pathSegments.last), ['tesi.docx']);

    // Un file ricomparso (OneDrive che risincronizza) non sovrascrive i dati veri.
    await File(at(to, 'profiles.hive')).writeAsString('aggiornata');
    await File(at(from, 'profiles.hive')).writeAsString('vecchia');
    await StorageService.moveBoxes(from: from.path, to: to.path);
    expect(await File(at(to, 'profiles.hive')).readAsString(), 'aggiornata');
  });

  test('installazione nuova: niente da spostare', () async {
    await StorageService.moveBoxes(from: from.path, to: at(to, 'nuova'));
    expect(Directory(at(to, 'nuova')).existsSync(), isTrue);
  });
}
