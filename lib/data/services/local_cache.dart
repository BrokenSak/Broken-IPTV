import 'storage_service.dart';

/// Butta i cataloghi e le guide TV scaricati, che l'app rifà da sola: quando una
/// playlist cambia, o quando si svuotano i dati.
Future<void> clearCatalogCache() async {
  try {
    await StorageService.catalogs.delete(recursive: true);
  } catch (_) {} // Non c'è, o Windows tiene aperto un file.
}
