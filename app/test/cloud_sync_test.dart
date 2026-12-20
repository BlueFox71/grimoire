import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimoire/core/cloud_api.dart';
import 'package:grimoire/core/cloud_sync.dart';
import 'package:grimoire/core/library_controller.dart';
import 'package:grimoire/core/model.dart';

import 'test_helpers.dart';

/// Cloud en mémoire : copie JSON (comme le vrai), versions numérotées, 412 si la version ne correspond pas.
class FakeCloud extends CloudApi {
  String? stored;
  int version = 0;
  bool offline = false;
  int uploads = 0;
  final List<String?> ifMatches = [];
  Completer<void>? holdDownload;
  void Function()? beforeUpload;

  FakeCloud() : super('https://test', 'k');

  Library? get library => stored == null ? null : Library.fromJson(jsonDecode(stored!) as Map<String, dynamic>);
  void setLibrary(Library lib) {
    stored = jsonEncode(lib.toJson());
    version++;
  }

  @override
  Future<CloudCopy?> download() async {
    if (offline) throw CloudUnavailable();
    final snapshot = stored;
    final v = version;
    if (holdDownload != null) await holdDownload!.future;
    if (snapshot == null) return null;
    return CloudCopy(Library.fromJson(jsonDecode(snapshot) as Map<String, dynamic>), 'v$v');
  }

  @override
  Future<String> upload(Library lib, {String? ifMatch}) async {
    if (offline) throw CloudUnavailable();
    final hook = beforeUpload;
    beforeUpload = null;
    hook?.call();
    ifMatches.add(ifMatch);
    final current = stored == null ? null : 'v$version';
    if (ifMatch != current) throw CloudConflict();
    uploads++;
    setLibrary(lib);
    return 'v$version';
  }
}

void main() {
  late Directory dir;
  late File state;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('cloud_sync_test');
    state = File('${dir.path}/cloud_state.json');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  LibraryController controller(Library lib) => LibraryController(MemoryStore(), initial: lib);

  test('empty cloud gets local library', () async {
    final c = controller(Library()..books['a'] = book('a'));
    final cloud = FakeCloud();
    await CloudSync(c, cloud, state).pull();
    expect(cloud.library!.books.keys, ['a']);
    expect(cloud.ifMatches, [null]);
  });

  test('cloud changes are merged in', () async {
    final c = controller(Library()..books['a'] = book('a'));
    final cloud = FakeCloud()..setLibrary(Library()..books['a'] = book('a')..books['b'] = book('b'));
    await CloudSync(c, cloud, state).pull();
    expect(c.library.books.keys.toSet(), {'a', 'b'});
    expect(cloud.uploads, 0);
  });

  test('applying cloud does not mark dirty when nothing new locally', () async {
    final c = controller(Library());
    final cloud = FakeCloud()..setLibrary(Library()..books['b'] = book('b'));
    final sync = CloudSync(c, cloud, state, debounce: Duration.zero);
    c.onUserChange = sync.markChanged;
    await sync.pull();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(cloud.uploads, 0);
    expect(jsonDecode(state.readAsStringSync())['dirty'], false);
  });

  test('local edit is uploaded after debounce', () async {
    final c = controller(Library()..books['a'] = book('a'));
    final cloud = FakeCloud()..setLibrary(Library()..books['a'] = book('a'));
    final sync = CloudSync(c, cloud, state, debounce: const Duration(milliseconds: 10));
    c.onUserChange = sync.markChanged;
    await sync.pull();
    c.edit('a', 'rating', (b) => b.rating = 5);
    expect(cloud.uploads, 0);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(cloud.uploads, 1);
    expect(cloud.library!.books['a']!.rating, 5);
  });

  test('edit during download survives', () async {
    final c = controller(Library()..books['a'] = book('a'));
    final cloud = FakeCloud()..setLibrary(Library()..books['a'] = book('a')..books['b'] = book('b'));
    final sync = CloudSync(c, cloud, state, debounce: const Duration(hours: 1));
    c.onUserChange = sync.markChanged;
    cloud.holdDownload = Completer();
    final pulling = sync.pull();
    await Future<void>.delayed(Duration.zero);
    c.edit('a', 'rating', (b) => b.rating = 3);
    cloud.holdDownload!.complete();
    await pulling;
    expect(c.library.books['a']!.rating, 3);
    expect(c.library.books.keys.toSet(), {'a', 'b'});
    expect(cloud.library!.books['a']!.rating, 3);
    sync.dispose();
  });

  test('conflict refetches and merges', () async {
    final c = controller(Library()..books['a'] = book('a'));
    final cloud = FakeCloud();
    final sync = CloudSync(c, cloud, state, debounce: const Duration(hours: 1));
    c.onUserChange = sync.markChanged;
    await sync.pull(); // cloud = {a}
    c.edit('a', 'rating', (b) => b.rating = 2);
    // Un autre appareil ajoute « c » juste avant notre envoi.
    cloud.beforeUpload = () => cloud.setLibrary(cloud.library!..books['c'] = book('c'));
    await sync.flush();
    expect(cloud.library!.books.keys.toSet(), {'a', 'c'});
    expect(cloud.library!.books['a']!.rating, 2);
    expect(c.library.books.keys.toSet(), {'a', 'c'});
    sync.dispose();
  });

  test('offline keeps pending and pending survives restart', () async {
    final c = controller(Library()..books['a'] = book('a'));
    final cloud = FakeCloud()..setLibrary(Library()..books['a'] = book('a'));
    final first = CloudSync(c, cloud, state, debounce: const Duration(hours: 1));
    c.onUserChange = first.markChanged;
    await first.pull();
    cloud.offline = true;
    c.edit('a', 'comment', (b) => b.comment = 'hors ligne');
    await first.flush();
    first.dispose();
    expect(jsonDecode(state.readAsStringSync())['dirty'], true);

    cloud.offline = false;
    final second = CloudSync(c, cloud, state);
    await second.pull();
    expect(cloud.library!.books['a']!.comment, 'hors ligne');
    expect(jsonDecode(state.readAsStringSync())['dirty'], false);
  });
}
