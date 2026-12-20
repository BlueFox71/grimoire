import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimoire/core/app_update.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeInstaller implements ApkInstaller {
  bool allowed;
  bool grantOnRequest;
  File? installed;
  FakeInstaller({this.allowed = true, this.grantOnRequest = true});
  @override
  Future<bool> canInstall() async => allowed;
  @override
  Future<bool> requestPermission() async => allowed = grantOnRequest;
  @override
  Future<void> install(File apk) async => installed = apk;
}

final apkBytes = utf8.encode('APK-1.4.0');

Map<String, dynamic> release({String tag = 'v1.4.0', List<int>? bytes, String? digest}) => {
      'tag_name': tag,
      'body': '<!-- version: 1.4.0 -->\n### Nouveautés\n- Truc',
      'assets': [
        {'name': 'Grimoire-Setup-1.4.0.exe', 'size': 10, 'digest': 'sha256:00', 'browser_download_url': 'https://gh/exe'},
        {
          'name': 'Grimoire-1.4.0.apk',
          'size': (bytes ?? apkBytes).length,
          'digest': digest ?? 'sha256:${sha256.convert(bytes ?? apkBytes)}',
          'browser_download_url': 'https://gh/apk',
        },
      ],
    };

void main() {
  late Directory dir;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('app_update_test');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  AppUpdateService service(MockClient client, {String installed = '1.3.0', FakeInstaller? installer}) => AppUpdateService(
        client: client,
        installedVersion: installed,
        cacheDir: dir,
        installer: installer ?? FakeInstaller(),
      );

  MockClient github(Map<String, dynamic> latest, {List<int>? served}) => MockClient((r) async {
        if (r.url.toString() == 'https://api.github.com/repos/BlueFox71/grimoire/releases/latest') {
          return http.Response.bytes(utf8.encode(jsonEncode(latest)), 200);
        }
        if (r.url.toString() == 'https://gh/apk') return http.Response.bytes(served ?? apkBytes, 200);
        return http.Response('', 404);
      });

  test('version comparison', () {
    expect(isNewerVersion('1.4.0', '1.3.0'), isTrue);
    expect(isNewerVersion('1.10.0', '1.9.9'), isTrue);
    expect(isNewerVersion('1.3.0', '1.3.0'), isFalse);
    expect(isNewerVersion('1.2.9', '1.3.0'), isFalse);
  });

  test('a newer release with an apk is offered, with its notes without the marker', () async {
    final s = service(github(release()));
    await s.check();
    expect(s.available!.version, '1.4.0');
    expect(s.available!.notes, '### Nouveautés\n- Truc');
    expect(await s.shouldPrompt(), isTrue);
  });

  test('same version, offline or no apk: nothing offered', () async {
    final same = service(github(release(tag: 'v1.3.0')));
    await same.check();
    expect(same.available, isNull);
    final offline = service(MockClient((_) async => throw const SocketException('x')));
    await offline.check();
    expect(offline.available, isNull);
    final noApk = service(github({'tag_name': 'v1.4.0', 'assets': []}));
    await noApk.check();
    expect(noApk.available, isNull);
  });

  test('later is remembered for that version only', () async {
    final s = service(github(release()));
    await s.check();
    await s.dismiss();
    expect(await s.shouldPrompt(), isFalse);
    final next = service(github(release(tag: 'v1.5.0')));
    await next.check();
    expect(await next.shouldPrompt(), isTrue);
  });

  test('update downloads, checks the fingerprint and opens the installer', () async {
    final installer = FakeInstaller();
    final s = service(github(release()), installer: installer);
    await s.check();
    expect(await s.update(), UpdateOutcome.installerOpened);
    expect(installer.installed!.readAsBytesSync(), apkBytes);
  });

  test('a file that does not match the fingerprint is never installed', () async {
    final installer = FakeInstaller();
    final s = service(github(release(), served: utf8.encode('APK-PIRATE')), installer: installer);
    await s.check();
    expect(await s.update(), UpdateOutcome.failed);
    expect(installer.installed, isNull);
  });

  test('install permission refused', () async {
    final installer = FakeInstaller(allowed: false, grantOnRequest: false);
    final s = service(github(release()), installer: installer);
    await s.check();
    expect(await s.update(), UpdateOutcome.permissionDenied);
    expect(installer.installed, isNull);
  });
}
