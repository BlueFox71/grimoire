import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Mise à jour de l'appli sur le téléphone : la dernière release GitHub (publique) porte l'APK
/// et les notes de RELEASE_NOTES.md. Sous Windows, c'est le Grenier qui met à jour.
const latestReleaseUrl = 'https://api.github.com/repos/BlueFox71/grimoire/releases/latest';

@immutable
class AppRelease {
  final String version;
  final String apkUrl;
  final int size;
  final String sha256;
  final String? notes;
  const AppRelease({required this.version, required this.apkUrl, required this.size, required this.sha256, this.notes});

  /// Release GitHub → version proposée ; null s'il manque l'APK ou son empreinte.
  static AppRelease? fromGitHub(Object? j) {
    if (j is! Map<String, dynamic>) return null;
    final tag = j['tag_name'];
    if (tag is! String) return null;
    for (final a in (j['assets'] as List? ?? const [])) {
      if (a is! Map<String, dynamic>) continue;
      final (name, url, size, digest) = (a['name'], a['browser_download_url'], a['size'], a['digest']);
      if (name is! String || !name.endsWith('.apk') || url is! String || size is! int) continue;
      if (digest is! String || !digest.startsWith('sha256:')) continue;
      final body = j['body'];
      final notes = body is String ? body.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '').trim() : '';
      return AppRelease(
        version: tag.replaceFirst(RegExp('^v'), ''),
        apkUrl: url,
        size: size,
        sha256: digest.substring(7).toLowerCase(),
        notes: notes.isEmpty ? null : notes,
      );
    }
    return null;
  }
}

/// « 1.10.0 » est plus récent que « 1.9.2 ».
bool isNewerVersion(String candidate, String installed) {
  List<int> parts(String v) => [for (final p in v.split('+').first.split('.')) int.tryParse(p) ?? 0];
  final a = parts(candidate), b = parts(installed);
  for (var i = 0; i < 3; i++) {
    final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

/// Lance l'installateur d'Android (implémentation réelle : [AndroidApkInstaller]).
abstract class ApkInstaller {
  Future<bool> canInstall();

  /// Ouvre le réglage « Installer des applis inconnues » ; renvoie l'autorisation au retour.
  Future<bool> requestPermission();

  Future<void> install(File apk);
}

class AndroidApkInstaller implements ApkInstaller {
  static const _channel = MethodChannel('fr.jules.grimoire/apk_install');
  @override
  Future<bool> canInstall() async => await _channel.invokeMethod<bool>('canInstall') ?? false;
  @override
  Future<bool> requestPermission() async => await _channel.invokeMethod<bool>('requestPermission') ?? false;
  @override
  Future<void> install(File apk) => _channel.invokeMethod<void>('install', {'path': apk.path});
}

enum UpdateOutcome { installerOpened, permissionDenied, failed }

class AppUpdateService extends ChangeNotifier {
  final http.Client client;
  final String installedVersion;
  final Directory cacheDir;
  final ApkInstaller installer;

  static const _dismissedKey = 'dismissedUpdate';

  AppRelease? _available;
  double? _progress;

  AppUpdateService({required this.client, required this.installedVersion, required this.cacheDir, required this.installer});

  /// Version plus récente que celle installée, si elle existe.
  AppRelease? get available => _available;

  /// Avancement du téléchargement (0 à 1), null hors téléchargement.
  double? get progress => _progress;

  File get _file => File('${cacheDir.path}${Platform.pathSeparator}update.apk');

  Future<void> check() async {
    try {
      final res = await client
          .get(Uri.parse(latestReleaseUrl), headers: {'Accept': 'application/vnd.github+json'})
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return;
      final r = AppRelease.fromGitHub(jsonDecode(utf8.decode(res.bodyBytes)));
      _available = r != null && isNewerVersion(r.version, installedVersion) ? r : null;
      notifyListeners();
    } catch (_) {
      // Hors ligne ou réponse illisible : rien à proposer cette fois.
    }
  }

  /// À proposer : une nouvelle version pour laquelle Jules n'a pas répondu « Plus tard ».
  Future<bool> shouldPrompt() async {
    final r = _available;
    if (r == null) return false;
    return (await SharedPreferences.getInstance()).getString(_dismissedKey) != r.version;
  }

  Future<void> dismiss() async {
    final r = _available;
    if (r != null) await (await SharedPreferences.getInstance()).setString(_dismissedKey, r.version);
  }

  Future<UpdateOutcome> update() async {
    final r = _available;
    if (r == null || _progress != null) return UpdateOutcome.failed;
    try {
      if (!await installer.canInstall() && !await installer.requestPermission()) return UpdateOutcome.permissionDenied;
    } on PlatformException {
      return UpdateOutcome.permissionDenied;
    }
    _setProgress(0);
    try {
      if (!await _download(r)) {
        await _deleteFile();
        return UpdateOutcome.failed;
      }
      await installer.install(_file);
      return UpdateOutcome.installerOpened;
    } catch (_) {
      await _deleteFile();
      return UpdateOutcome.failed;
    } finally {
      _setProgress(null);
    }
  }

  /// Télécharge l'APK ; vrai seulement si sa taille et son empreinte sont celles annoncées par GitHub.
  Future<bool> _download(AppRelease r) async {
    final res = await client.send(http.Request('GET', Uri.parse(r.apkUrl))).timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) return false;
    await cacheDir.create(recursive: true);
    final sink = _file.openWrite();
    final digest = _DigestSink();
    final hasher = sha256.startChunkedConversion(digest);
    var received = 0;
    try {
      await for (final chunk in res.stream.timeout(const Duration(seconds: 30))) {
        sink.add(chunk);
        hasher.add(chunk);
        received += chunk.length;
        if (r.size > 0) _setProgress((received / r.size).clamp(0.0, 1.0));
      }
    } finally {
      await sink.close();
      hasher.close();
    }
    return received == r.size && digest.value.toString() == r.sha256;
  }

  Future<void> _deleteFile() async {
    try {
      if (await _file.exists()) await _file.delete();
    } catch (_) {}
  }

  void _setProgress(double? v) {
    _progress = v;
    notifyListeners();
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
