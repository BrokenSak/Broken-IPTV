import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'storage_service.dart';

/// Butta i cataloghi e le guide TV scaricati, che l'app rifà da sola.
///
/// Serve quando la playlist cambia: la cache è legata al profilo, non
/// all'indirizzo, e senza questo si vedrebbero ancora i titoli di prima.
Future<void> clearCatalogCache() async {
  await StorageService.catalogCacheBox.clear();
  // Bulk EPG files (one per profile), best-effort.
  try {
    final dir = await getApplicationSupportDirectory();
    await for (final f in dir.list()) {
      if (f is File && f.uri.pathSegments.last.startsWith('epg_')) {
        await f.delete();
      }
    }
  } catch (_) {}
}
