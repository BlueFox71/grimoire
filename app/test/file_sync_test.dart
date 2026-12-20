import 'package:flutter_test/flutter_test.dart';
import 'package:grimoire/core/file_sync.dart';
import 'package:grimoire/core/model.dart';

import 'test_helpers.dart';

void main() {
  test('file name carries the date', () {
    expect(libraryFileName(DateTime(2026, 3, 7)), 'grimoire-2026-03-07.json');
  });

  test('library file round-trip', () {
    final lib = Library()..books['a'] = book('a', status: ReadStatus.read, rating: 4);
    final back = decodeLibraryFile(encodeLibraryFile(lib, 'PC', DateTime.utc(2026)));
    expect(back.books['a']!.status, ReadStatus.read);
    expect(back.books['a']!.rating, 4);
  });

  test('foreign files are refused', () {
    for (final text in ['', 'pas du json', '{"hello":1}', '{"app":"grimoire","hosts":[]}', '[1,2]']) {
      expect(() => decodeLibraryFile(text), throwsFormatException, reason: text);
    }
  });

  test('importing a file merges both libraries', () {
    final here = Library()..books['a'] = book('a');
    final there = Library()..books['b'] = book('b');
    final r = mergeLibraryFile(here, encodeLibraryFile(there, 'tel', DateTime.utc(2026)));
    expect(r.merged.books.keys.toSet(), {'a', 'b'});
    expect(r.changedOnA, 1);
    expect(here.books.keys, ['a']);
  });
}
