import 'dart:convert';
import 'dart:io';

import 'package:cryptography/dart.dart';
import 'package:dio/dio.dart';

/// A newer release the app can offer to install.
class UpdateInfo {
  const UpdateInfo({
    required this.build,
    required this.version,
    required this.notes,
    required this.downloadUrl,
    required this.sha256,
  });

  final int build;
  final String version;
  final String notes;

  /// The APK (Android) or installer EXE (Windows) to fetch.
  final String downloadUrl;

  /// L'impronta del file pubblicata insieme alla versione, null se manca.
  final String? sha256;
}

/// Il file scaricato non è quello pubblicato: non va aperto.
class UpdateMismatchException implements Exception {
  const UpdateMismatchException();
}

/// Checks a small `version.json` published in the repo for a newer build, and
/// downloads the platform artifact. Install itself is triggered by the caller
/// (system installer on Android, run the installer on Windows) — a sideload
/// app can't self-install silently.
class UpdateService {
  UpdateService({Dio? dio})
      : _dio = dio ??
            // Senza limiti, su una rete muta l'avviso girava per sempre.
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 60),
            ));

  final Dio _dio;

  /// Raw file on the main branch: updating it is just a commit, and it's read
  /// through GitHub's CDN. The `apk`/`exe` fields point at the stable
  /// `releases/latest/download/...` URLs.
  static const _versionUrl =
      'https://raw.githubusercontent.com/BrokenSak/Broken-IPTV/main/version.json';

  /// Quello che ha detto l'ultimo controllo riuscito.
  UpdateInfo? latest;

  /// Rilegge la versione pubblicata: [latest] diventa la novità, o null se
  /// [currentBuild] è già l'ultima. Falso, e [latest] resta com'era, se non si
  /// riesce a saperlo. Non lancia mai.
  Future<bool> check(int currentBuild) async {
    try {
      final resp = await _dio.get<String>(
        _versionUrl,
        options: Options(
          // ⚠️ Fetch as text and decode by hand. raw.githubusercontent serves
          // .json files as `text/plain`, and dio only auto-decodes when the
          // content type says JSON — so asking for ResponseType.json handed
          // back a String, the old `data is! Map` guard swallowed it, and
          // every check answered "no update". That bug shipped in 1.2.0 and
          // made the whole updater dead on arrival. Don't reintroduce it:
          // decoding here doesn't care what the server labels the body.
          responseType: ResponseType.plain,
          // Avoid a stale cached copy hiding a fresh release.
          headers: const {'Cache-Control': 'no-cache'},
        ),
      );
      final data = jsonDecode(resp.data ?? '');
      if (data is! Map) return false;
      latest = updateFromJson(data.cast<String, dynamic>(), currentBuild);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Downloads the artifact to [savePath], reporting 0..1 progress, and checks
  /// it against [UpdateInfo.sha256]. Se lì c'è già il file giusto (la conferma
  /// di Android annullata, o il permesso ancora da dare) non lo riscarica.
  ///
  /// ⚠️ Un file che non corrisponde — o di cui non si conosce l'impronta — si
  /// cancella: chi chiama sta per **eseguirlo**.
  Future<void> download(
    UpdateInfo info,
    String savePath, {
    void Function(double progress)? onProgress,
  }) async {
    final expected = info.sha256;
    if (expected == null) throw const UpdateMismatchException();
    final file = File(savePath);
    if (await file.exists() && await _digest(file) == expected) return;
    await _dio.download(
      info.downloadUrl,
      savePath,
      onReceiveProgress: (received, total) {
        if (total > 0) onProgress?.call(received / total);
      },
    );
    if (await _digest(file) != expected) {
      await file.delete();
      throw const UpdateMismatchException();
    }
  }

  static Future<String> _digest(File file) async {
    final sink = const DartSha256().newHashSink();
    await file.openRead().forEach(sink.add);
    sink.close();
    return [for (final b in sink.hashSync().bytes) b.toRadixString(16).padLeft(2, '0')]
        .join();
  }
}

int? _asInt(dynamic v) {
  if (v is num) return v.toInt();
  return int.tryParse(v?.toString() ?? '');
}

/// Pure comparison (testable): pick the right artifact for the platform and
/// only return it when [json]'s build is strictly newer than [currentBuild].
/// [isWindows] defaults to the real platform; tests pass it explicitly (the
/// test host is itself Windows, so it must override rather than OR).
UpdateInfo? updateFromJson(
  Map<String, dynamic> json,
  int currentBuild, {
  bool? isWindows,
}) {
  final build = _asInt(json['build']);
  if (build == null || build <= currentBuild) return null;

  final key = (isWindows ?? Platform.isWindows) ? 'exe' : 'apk';
  final url = json[key] as String?;
  if (url == null || url.isEmpty) return null;

  final hash = json['${key}Sha256']?.toString().toLowerCase();
  return UpdateInfo(
    build: build,
    version: json['version']?.toString() ?? '',
    notes: json['notes']?.toString() ?? '',
    downloadUrl: url,
    sha256: hash != null && RegExp(r'^[0-9a-f]{64}$').hasMatch(hash) ? hash : null,
  );
}
