import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimoire/core/cloud_api.dart';
import 'package:grimoire/core/library_controller.dart';
import 'package:grimoire/core/model.dart';
import 'package:grimoire/ui/add_book_screen.dart';
import 'package:grimoire/ui/book_screen.dart';
import 'package:grimoire/ui/cover_picker.dart';
import 'package:grimoire/ui/theme.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';

import 'test_helpers.dart';

final png = img.encodePng(img.Image(width: 40, height: 60));

CoverSource source({List<int>? picked, Future<String> Function(List<int>)? upload}) => CoverSource(
      pickImage: ({required camera}) async => picked,
      upload: upload ?? (jpeg) async => 'https://cloud/covers/c-000000000001.jpg',
    );

Widget wrap(LibraryController c, CoverSource s, Widget home) => MultiProvider(
      providers: [ChangeNotifierProvider.value(value: c), Provider.value(value: s)],
      child: MaterialApp(theme: grimoireLight(), home: home),
    );

Future<void> pasteLink(WidgetTester tester, String url) async {
  await tester.tap(find.text("Coller l'adresse d'une image"));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('cover-link')), url);
  await tester.tap(find.text('Utiliser'));
  await tester.pumpAndSettle();
}

/// La réduction de l'image tourne dans un isolat : laisser passer du vrai temps jusqu'à la fin de l'envoi.
Future<void> waitForImage(WidgetTester tester) async {
  for (var i = 0; i < 100 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty || i < 2; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  Future<LibraryController> openForm(WidgetTester tester, CoverSource s) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = LibraryController(MemoryStore(), initial: Library());
    await tester.pumpWidget(wrap(c, s, AddBookScreen(search: (_) async => [])));
    await tester.tap(find.text('Ajouter à la main'));
    await tester.pumpAndSettle();
    return c;
  }

  testWidgets('manual add keeps series, volume, summary and a pasted cover link', (tester) async {
    final c = await openForm(tester, source());
    await tester.enterText(find.byKey(const Key('manual-title')), 'Mon livre');
    await tester.enterText(find.byKey(const Key('manual-author')), 'Une Autrice, Un Auteur');
    await tester.enterText(find.byKey(const Key('manual-series')), 'Ma saga');
    await tester.enterText(find.byKey(const Key('manual-volume')), '2');
    await tester.enterText(find.byKey(const Key('manual-summary')), 'Il était une fois.');
    await tester.tap(find.text('Couverture'));
    await tester.pumpAndSettle();
    await pasteLink(tester, 'https://exemple.fr/couv.jpg');
    await tester.tap(find.text('Créer la fiche'));
    await tester.pumpAndSettle();
    final b = c.library.visible.single;
    expect(b.authors, ['Une Autrice', 'Un Auteur']);
    expect(b.series, 'Ma saga');
    expect(b.volume, 2);
    expect(b.summary, 'Il était une fois.');
    expect(b.customCoverUrl, 'https://exemple.fr/couv.jpg');
    expect(b.updatedAt['cover'], isNotNull);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a chosen image is shrunk, sent to the cloud and used as cover', (tester) async {
    List<int>? sent;
    final c = await openForm(tester, source(picked: png, upload: (jpeg) async {
      sent = jpeg;
      return 'https://cloud/covers/c-00000000000a.jpg';
    }));
    await tester.enterText(find.byKey(const Key('manual-title')), 'Avec image');
    await tester.tap(find.text('Couverture'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choisir une image'));
    await waitForImage(tester);
    expect(img.decodeJpg(Uint8List.fromList(sent!)), isNotNull);
    await tester.tap(find.text('Créer la fiche'));
    await tester.pumpAndSettle();
    expect(c.library.visible.single.customCoverUrl, 'https://cloud/covers/c-00000000000a.jpg');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('offline image upload explains and changes nothing', (tester) async {
    final c = await openForm(tester, source(picked: png, upload: (_) async => throw CloudUnavailable()));
    await tester.enterText(find.byKey(const Key('manual-title')), 'Hors ligne');
    await tester.tap(find.text('Couverture'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choisir une image'));
    await waitForImage(tester);
    expect(find.text('Il faut Internet pour ajouter une image. Réessaie une fois connecté.'), findsOneWidget);
    await tester.tap(find.text('Créer la fiche'));
    await tester.pumpAndSettle();
    expect(c.library.visible.single.customCoverUrl, isNull);
    await tester.pump(const Duration(seconds: 1));
  });

  Future<LibraryController> openBook(WidgetTester tester, Book b) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = LibraryController(MemoryStore(), initial: Library()..books[b.id] = b);
    await tester.pumpWidget(wrap(c, source(), BookScreen(bookId: b.id)));
    await tester.pumpAndSettle();
    return c;
  }

  testWidgets('tapping the cover of any book sets then resets a custom cover', (tester) async {
    final c = await openBook(tester, book('bn:1')..coverUrl = 'https://booknode/1.jpg');
    expect(find.byTooltip('Modifier'), findsNothing);
    await tester.tap(find.byKey(const Key('book-cover')));
    await tester.pumpAndSettle();
    await pasteLink(tester, 'https://exemple.fr/mienne.jpg');
    expect(c.book('bn:1')!.customCoverUrl, 'https://exemple.fr/mienne.jpg');
    expect(c.book('bn:1')!.userEditedAt['cover'], isNotNull);
    await tester.tap(find.byKey(const Key('book-cover')));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Revenir à la couverture d'origine"));
    await tester.pumpAndSettle();
    expect(c.book('bn:1')!.customCoverUrl, isNull);
    expect(c.book('bn:1')!.displayCoverUrl, 'https://booknode/1.jpg');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a hand-added book can be corrected with Modifier', (tester) async {
    final c = await openBook(tester, book('local:abc', title: 'Tite'));
    await tester.tap(find.byTooltip('Modifier'));
    await tester.pumpAndSettle();
    expect(find.text('Modifier le livre'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('manual-title')), 'Titre corrigé');
    await tester.enterText(find.byKey(const Key('manual-volume')), '1,5');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    final b = c.book('local:abc')!;
    expect(b.title, 'Titre corrigé');
    expect(b.volume, 1.5);
    expect(b.userEditedAt['booknode'], isNotNull);
    expect(find.text('Titre corrigé'), findsWidgets);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a volume that is not a finite number is ignored, never stored', (tester) async {
    final c = await openBook(tester, book('local:n', title: 'N')..volume = 3);
    await tester.tap(find.byTooltip('Modifier'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('manual-volume')), 'Infinity');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(c.book('local:n')!.volume, isNull);
    expect(() => jsonEncode(c.library.toJson()), returnsNormally);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('Modifier with only a new cover does not touch the other fields', (tester) async {
    final c = await openBook(tester, book('local:m', title: 'M'));
    await tester.tap(find.byTooltip('Modifier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Couverture'));
    await tester.pumpAndSettle();
    await pasteLink(tester, 'https://exemple.fr/m.jpg');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(c.book('local:m')!.customCoverUrl, 'https://exemple.fr/m.jpg');
    expect(c.book('local:m')!.updatedAt['booknode'], isNull);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the system back button does not close the upload progress', (tester) async {
    final gate = Completer<String>();
    final c = await openForm(tester, source(picked: png, upload: (_) => gate.future));
    await tester.enterText(find.byKey(const Key('manual-title')), 'Patience');
    await tester.tap(find.text('Couverture'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choisir une image'));
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    gate.complete('https://cloud/covers/c-00000000000b.jpg');
    await waitForImage(tester);
    expect(find.text('Nouveau livre'), findsOneWidget);
    await tester.tap(find.text('Créer la fiche'));
    await tester.pumpAndSettle();
    expect(c.library.visible.single.customCoverUrl, 'https://cloud/covers/c-00000000000b.jpg');
    await tester.pump(const Duration(seconds: 1));
  });
}
