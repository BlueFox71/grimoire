import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimoire/core/app_update.dart';
import 'package:grimoire/ui/theme.dart';
import 'package:grimoire/ui/update_prompt.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_update_test.dart' show FakeInstaller;

final apk = utf8.encode('APK');

MockClient github() => MockClient((r) async {
      if (r.url.host == 'api.github.com') {
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'tag_name': 'v9.0.0',
            'body': '<!-- version: 9.0.0 -->\n### Nouveautés\n- Des couvertures',
            'assets': [
              {'name': 'Grimoire-9.0.0.apk', 'size': apk.length, 'digest': 'sha256:${sha256.convert(apk)}', 'browser_download_url': 'https://gh/apk'},
            ],
          })),
          200,
        );
      }
      return http.Response.bytes(apk, 200);
    });

void main() {
  late Directory dir;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('update_prompt_test');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<FakeInstaller> pumpPrompt(WidgetTester tester) async {
    final installer = FakeInstaller();
    final service = AppUpdateService(client: github(), installedVersion: '1.3.0', cacheDir: dir, installer: installer);
    await tester.pumpWidget(MaterialApp(
      theme: grimoireLight(),
      home: UpdatePrompt(service: service, child: const Scaffold(body: Text('accueil'))),
    ));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
    return installer;
  }

  testWidgets('a new version opens the prompt with its notes; later is remembered', (tester) async {
    await pumpPrompt(tester);
    expect(find.text('Nouvelle version disponible'), findsOneWidget);
    expect(find.text('La version 9.0.0 de Grimoire est prête.'), findsOneWidget);
    expect(find.text('Des couvertures'), findsOneWidget);
    await tester.tap(find.text('Plus tard'));
    await tester.pumpAndSettle();
    expect(find.text('Nouvelle version disponible'), findsNothing);
    expect((await SharedPreferences.getInstance()).getString('dismissedUpdate'), '9.0.0');
  });

  testWidgets('update downloads and opens the installer', (tester) async {
    final installer = await pumpPrompt(tester);
    await tester.tap(find.text('Mettre à jour'));
    for (var i = 0; i < 20 && installer.installed == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(installer.installed, isNotNull);
    expect(find.text('accueil'), findsOneWidget);
  });
}
