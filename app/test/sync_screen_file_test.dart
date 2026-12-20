import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimoire/core/file_sync.dart';
import 'package:grimoire/core/library_controller.dart';
import 'package:grimoire/core/model.dart';
import 'package:grimoire/ui/sync_screen.dart';
import 'package:grimoire/ui/theme.dart';
import 'package:provider/provider.dart';

import 'test_helpers.dart';

Widget app(LibraryController c, FileSyncIo io) => ChangeNotifierProvider.value(
      value: c,
      child: MaterialApp(theme: grimoireLight(), home: SyncScreen(io: io)),
    );

void main() {
  testWidgets('export saves the whole library in a file', (tester) async {
    final c = LibraryController(MemoryStore(), initial: Library()..books['a'] = book('a'));
    String? name;
    String? content;
    final io = FileSyncIo(
      pick: () async => null,
      save: (n, t) async {
        name = n;
        content = t;
        return true;
      },
    );
    await tester.pumpWidget(app(c, io));
    await tester.tap(find.text('Exporter ma bibliothèque'));
    await tester.pumpAndSettle();
    expect(name, startsWith('grimoire-'));
    expect(decodeLibraryFile(content!).books.keys, ['a']);
    expect(find.textContaining('Fichier enregistré'), findsOneWidget);
  });

  testWidgets('import merges the file and backs up first', (tester) async {
    final store = MemoryStore();
    final c = LibraryController(store, initial: Library()..books['a'] = book('a'));
    final other = encodeLibraryFile(Library()..books['b'] = book('b'), 'tel', DateTime.utc(2026));
    await tester.pumpWidget(app(c, FileSyncIo(pick: () async => other, save: (_, _) async => true)));
    await tester.tap(find.text('Importer un fichier'));
    await tester.pumpAndSettle();
    expect(c.library.books.keys.toSet(), {'a', 'b'});
    expect(store.backups, ['avant-import-fichier']);
    expect(find.text('Fichier importé : 1 livre mis à jour ici.'), findsOneWidget);
  });

  testWidgets('a wrong file changes nothing', (tester) async {
    final store = MemoryStore();
    final c = LibraryController(store, initial: Library()..books['a'] = book('a'));
    await tester.pumpWidget(app(c, FileSyncIo(pick: () async => '{"hello":1}', save: (_, _) async => true)));
    await tester.tap(find.text('Importer un fichier'));
    await tester.pumpAndSettle();
    expect(find.text("Ce fichier n'est pas une bibliothèque Grimoire."), findsOneWidget);
    expect(c.library.books.keys, ['a']);
    expect(store.backups, isEmpty);
  });
}
