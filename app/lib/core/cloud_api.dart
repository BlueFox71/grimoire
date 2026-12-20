import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'model.dart';

/// La bibliothèque telle qu'elle est dans le cloud, avec sa version.
class CloudCopy {
  final Library library;
  final String etag;
  CloudCopy(this.library, this.etag);
}

/// Le cloud a changé depuis la version donnée (412) : récupérer, fusionner, renvoyer.
class CloudConflict implements Exception {}

/// Réseau absent, délai dépassé ou réponse inattendue.
class CloudUnavailable implements Exception {}

/// Accès au Worker `grimoire` : une seule bibliothèque, compressée en gzip.
class CloudApi {
  final String _base;
  final Uri _library;
  final String _key;
  final http.Client _client;
  static const _timeout = Duration(seconds: 30);

  CloudApi(String baseUrl, this._key, {http.Client? client})
      : _base = baseUrl.replaceAll(RegExp(r'/+$'), ''),
        _library = Uri.parse('${baseUrl.replaceAll(RegExp(r'/+$'), '')}/library'),
        _client = client ?? http.Client();

  Future<http.Response> _send(Future<http.Response> Function() call) async {
    try {
      return await call().timeout(_timeout);
    } catch (_) {
      throw CloudUnavailable();
    }
  }

  /// null si le cloud est encore vide.
  Future<CloudCopy?> download() async {
    final res = await _send(() => _client.get(_library, headers: {'X-Grimoire-Key': _key}));
    if (res.statusCode == 404) return null;
    final etag = res.headers['etag'];
    if (res.statusCode != 200 || etag == null) throw CloudUnavailable();
    try {
      final j = jsonDecode(utf8.decode(gzip.decode(res.bodyBytes))) as Map<String, dynamic>;
      return CloudCopy(Library.fromJson(j), etag);
    } catch (_) {
      throw CloudUnavailable();
    }
  }

  /// Envoie [lib] si le cloud est encore à la version [ifMatch] (null : s'il est vide). Renvoie la nouvelle version.
  Future<String> upload(Library lib, {String? ifMatch}) async {
    final body = gzip.encode(utf8.encode(jsonEncode(lib.toJson())));
    final res = await _send(() => _client.put(
          _library,
          headers: {
            'X-Grimoire-Key': _key,
            'Content-Type': 'application/gzip',
            if (ifMatch != null) 'If-Match': ifMatch else 'If-None-Match': '*',
          },
          body: body,
        ));
    if (res.statusCode == 412) throw CloudConflict();
    if (res.statusCode != 200) throw CloudUnavailable();
    try {
      return (jsonDecode(res.body) as Map<String, dynamic>)['etag'] as String;
    } catch (_) {
      throw CloudUnavailable();
    }
  }

  /// En-têtes pour afficher une image : la clé seulement pour les couvertures de notre cloud.
  Map<String, String> headersFor(String url) => url.startsWith('$_base/') ? {'X-Grimoire-Key': _key} : const {};

  /// Envoie une couverture (JPEG) sous un nom neuf et renvoie son adresse.
  Future<String> uploadCover(List<int> jpeg) async {
    final r = Random.secure();
    final name = 'c-${List.generate(6, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}.jpg';
    final url = '$_base/covers/$name';
    final res = await _send(() => _client.put(
          Uri.parse(url),
          headers: {'X-Grimoire-Key': _key, 'Content-Type': 'image/jpeg'},
          body: jpeg,
        ));
    if (res.statusCode != 200) throw CloudUnavailable();
    return url;
  }
}
