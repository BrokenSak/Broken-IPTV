import 'dart:io';

import '../../core/off_thread.dart';
import '../../core/stable_hash.dart';
import 'storage_service.dart';

/// Disk cache for one playlist's catalogs (categories and stream lists).
///
/// Some panels (behind Cloudflare, or just overloaded) take tens of seconds to
/// answer the catalog actions. Keeping the raw answer makes every launch after
/// the first one instant, and doubles as an offline fallback: when the network
/// call fails (or returns an error page) and a copy exists — even a stale one —
/// we serve it instead of an empty catalog.
///
/// ⚠️ Un file per risposta, non un box Hive: lì ogni aggiornamento si metteva in
/// coda al precedente (40 MB al giorno, 430 dopo undici) e all'avvio si
/// rileggeva tutto.
class CatalogCache {
  CatalogCache(this.folder);

  CatalogCache.of(String profileId)
      : this(Directory(_in(StorageService.catalogs, profileId)));

  final Directory folder;

  static const ttl = Duration(hours: 24);

  /// Oltre, una copia che non si rinnova più è solo spazio occupato.
  static const _keep = Duration(days: 30);

  /// Dove sta la guida TV scaricata da [url]: a rinnovarla pensa [EpgStore].
  File guide(String url) => File(_in(folder, '${stableHash(url)}.xml'));

  File _file(String key) => File(_in(folder, stableHash(key)));

  static String _in(Directory d, String name) => '${d.path}${Platform.pathSeparator}$name';

  /// La copia di [key] passata a [parse], se non è più vecchia di [maxAge];
  /// senza [maxAge] va bene di qualunque età.
  Future<T?> read<T>(String key, T Function(List<int>) parse, {Duration? maxAge}) =>
      readCached(_file(key), parse, maxAge: maxAge);

  Future<void> put(String key, List<int> bytes) => writeCached(_file(key), bytes);

  /// "Aggiorna lista": da adesso le copie non valgono più come fresche, ma
  /// restano di riserva. Chi aggiorna col pannello giù non deve ritrovarsi
  /// senza la lista di ieri.
  Future<void> expire() => _each((file, stat) async {
        if (!file.path.endsWith('.xml') && _within(ttl, stat)) {
          await file.setLastModified(
              DateTime.now().subtract(ttl + const Duration(minutes: 1)));
        }
      });

  Future<void> prune() => _each((file, stat) async {
        if (!_within(_keep, stat)) await file.delete();
      });

  Future<void> clear() async {
    try {
      await folder.delete(recursive: true);
    } catch (_) {} // Non c'è, o Windows tiene aperto un file.
  }

  Future<void> _each(Future<void> Function(File, FileStat) visit) async {
    try {
      await for (final file in folder.list()) {
        if (file is File) await visit(file, await file.stat());
      }
    } catch (_) {}
  }
}

/// `abs`: salvata con l'orologio avanti, una copia non deve durare anni.
bool _within(Duration age, FileStat stat) =>
    DateTime.now().difference(stat.modified).abs() <= age;

/// Il contenuto di [file] passato a [parse]; null se manca, se è più vecchio di
/// [maxAge] o se non si legge. Un catalogo vero pesa decine di MB: disco e
/// lettura stanno fuori dal thread dell'interfaccia.
Future<T?> readCached<T>(File file, T Function(List<int>) parse, {Duration? maxAge}) async {
  try {
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file) return null;
    if (maxAge != null && !_within(maxAge, stat)) return null;
    return await _parseFile(file.path, stat.size, parse);
  } catch (_) {
    return null;
  }
}

Future<T> _parseFile<T>(String path, int size, T Function(List<int>) parse) =>
    offThread(size, () => parse(File(path).readAsBytesSync()));

/// Mette [bytes] al posto di [file], tutto o niente: con la spina staccata a
/// metà, un catalogo troncato sarebbe creduto buono per un giorno.
///
/// Non lancia: il disco pieno non deve costare la lista appena scaricata.
Future<void> writeCached(File file, List<int> bytes) async {
  final draft = File('${file.path}.${_drafts++}.tmp');
  try {
    await file.parent.create(recursive: true);
    await draft.writeAsBytes(bytes, flush: true);
    await draft.rename(file.path);
  } catch (_) {
    try {
      await draft.delete();
    } catch (_) {}
  }
}

int _drafts = 0;
