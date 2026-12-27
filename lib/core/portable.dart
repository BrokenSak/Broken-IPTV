import 'dart:io';

import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// La versione portatile per Windows: si estrae uno zip e si avvia, anche da
/// una chiavetta, e i dati restano in `dati` accanto al programma.
///
/// ⚠️ Il programma è **lo stesso** di quello installato: lo decide a runtime il
/// file [markerName] accanto all'eseguibile, che c'è solo nello zip. Così la
/// portatile che va a tutti è la build provata, non una terza compilazione.
abstract final class Portable {
  static const markerName = 'portatile.txt';
  static const dataFolder = 'dati';

  /// Sempre l'ultima stabile. È una costante e non un campo di `version.json`
  /// perché finisce al browser.
  static const downloadUrl =
      'https://github.com/BrokenSak/Broken-IPTV/releases/latest/download/BrokenIPTVPortatile.zip';

  static String? _dataPath;

  /// La cartella dei dati, null se questa copia è installata.
  static String? get dataPath => _dataPath;
  static bool get active => _dataPath != null;

  /// La cartella dei dati per l'eseguibile dato, null senza il file segnale.
  static String? dataPathFor(String executable) {
    final sep = Platform.pathSeparator;
    final folder = File(executable).parent.path;
    return File('$folder$sep$markerName').existsSync() ? '$folder$sep$dataFolder' : null;
  }

  /// Da chiamare prima di aprire qualunque archivio. Lancia
  /// [FileSystemException] se nella cartella non si può scrivere: meglio dirlo
  /// che ripiegare di nascosto sui dati della copia installata.
  static Future<void> init({String? executable}) async {
    _dataPath = null;
    if (!Platform.isWindows) return;
    final path = dataPathFor(executable ?? Platform.resolvedExecutable);
    if (path == null) return;
    final sep = Platform.pathSeparator;
    await Directory('$path${sep}temp').create(recursive: true);
    final probe = File('$path${sep}temp${sep}prova_scrittura');
    await probe.writeAsString('');
    await probe.delete();
    PathProviderPlatform.instance = PortablePaths(path);
    _dataPath = path;
  }

  /// Riporta sotto [data] un percorso salvato quando il programma stava
  /// altrove: una chiavetta cambia lettera da un PC all'altro.
  static String rebaseDownload(String saved, String data) {
    final name = saved.split(RegExp(r'[\\/]')).last;
    final sep = Platform.pathSeparator;
    return '$data${sep}downloads$sep$name';
  }
}

/// Tutte le cartelle dell'app dentro `dati`, comprese le copertine: sul PC che
/// ospita la chiavetta non deve restare niente.
class PortablePaths extends PathProviderPlatform {
  PortablePaths(this.root);

  final String root;

  Future<String> _folder(String name) async {
    final dir = Directory('$root${Platform.pathSeparator}$name');
    await dir.create(recursive: true);
    return dir.path;
  }

  @override
  Future<String?> getApplicationSupportPath() async => root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;

  @override
  Future<String?> getTemporaryPath() => _folder('temp');

  @override
  Future<String?> getApplicationCachePath() => _folder('temp');
}
