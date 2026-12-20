import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimoire/core/cloud_api.dart';
import 'package:grimoire/core/model.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'test_helpers.dart';

List<int> gz(Library lib) => gzip.encode(utf8.encode(jsonEncode(lib.toJson())));

void main() {
  test('download sends key and gunzips library', () async {
    late http.Request seen;
    final api = CloudApi('https://g.example', 'k', client: MockClient((r) async {
      seen = r;
      return http.Response.bytes(gz(Library()..books['a'] = book('a')), 200, headers: {'etag': '"e1"'});
    }));
    final copy = (await api.download())!;
    expect(seen.method, 'GET');
    expect(seen.url.toString(), 'https://g.example/library');
    expect(seen.headers['X-Grimoire-Key'], 'k');
    expect(copy.library.books.keys, ['a']);
    expect(copy.etag, '"e1"');
  });

  test('download returns null on 404', () async {
    final api = CloudApi('https://g.example', 'k', client: MockClient((_) async => http.Response('', 404)));
    expect(await api.download(), isNull);
  });

  test('upload gzips body and uses If-None-Match when no etag', () async {
    late http.Request seen;
    final api = CloudApi('https://g.example', 'k', client: MockClient((r) async {
      seen = r;
      return http.Response('{"etag":"\\"e2\\""}', 200);
    }));
    final etag = await api.upload(Library()..books['b'] = book('b'));
    expect(seen.method, 'PUT');
    expect(seen.headers['If-None-Match'], '*');
    expect(seen.headers.containsKey('If-Match'), isFalse);
    final back = Library.fromJson(jsonDecode(utf8.decode(gzip.decode(seen.bodyBytes))) as Map<String, dynamic>);
    expect(back.books.keys, ['b']);
    expect(etag, '"e2"');
  });

  test('upload uses If-Match when etag given', () async {
    late http.Request seen;
    final api = CloudApi('https://g.example', 'k', client: MockClient((r) async {
      seen = r;
      return http.Response('{"etag":"\\"e3\\""}', 200);
    }));
    await api.upload(Library(), ifMatch: '"e2"');
    expect(seen.headers['If-Match'], '"e2"');
    expect(seen.headers.containsKey('If-None-Match'), isFalse);
  });

  test('upload throws CloudConflict on 412', () async {
    final api = CloudApi('https://g.example', 'k', client: MockClient((_) async => http.Response('', 412)));
    await expectLater(api.upload(Library(), ifMatch: '"x"'), throwsA(isA<CloudConflict>()));
  });

  test('network error and other statuses throw CloudUnavailable', () async {
    final down = CloudApi('https://g.example', 'k', client: MockClient((_) async => throw const SocketException('x')));
    await expectLater(down.download(), throwsA(isA<CloudUnavailable>()));
    final broken = CloudApi('https://g.example', 'k', client: MockClient((_) async => http.Response('', 500)));
    await expectLater(broken.upload(Library()), throwsA(isA<CloudUnavailable>()));
  });

  test('uploadCover sends jpeg under a fresh covers/ name and returns its address', () async {
    late http.Request seen;
    final api = CloudApi('https://g.example/', 'k', client: MockClient((r) async {
      seen = r;
      return http.Response('', 200);
    }));
    final url = await api.uploadCover([1, 2, 3]);
    expect(seen.method, 'PUT');
    expect(seen.headers['X-Grimoire-Key'], 'k');
    expect(seen.bodyBytes, [1, 2, 3]);
    expect(url, matches(RegExp(r'^https://g\.example/covers/c-[0-9a-f]{12}\.jpg$')));
    expect(seen.url.toString(), url);
    expect(api.headersFor(url), {'X-Grimoire-Key': 'k'});
    expect(api.headersFor('https://books.google.com/x.jpg'), isEmpty);
  });

  test('uploadCover offline throws CloudUnavailable', () async {
    final api = CloudApi('https://g.example', 'k', client: MockClient((_) async => throw const SocketException('x')));
    await expectLater(api.uploadCover([1]), throwsA(isA<CloudUnavailable>()));
  });
}
