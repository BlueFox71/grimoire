import 'dart:convert';

import 'merge.dart';
import 'model.dart';

/// Synchro sans réseau : la bibliothèque passe d'un appareil à l'autre dans un fichier.

String libraryFileName(DateTime now) {
  String two(int n) => n.toString().padLeft(2, '0');
  return 'grimoire-${now.year}-${two(now.month)}-${two(now.day)}.json';
}

String encodeLibraryFile(Library lib, String deviceName, DateTime now) => jsonEncode({
      'app': 'grimoire',
      'kind': 'bibliotheque',
      'v': 1,
      'device': deviceName,
      'exportedAt': now.toUtc().toIso8601String(),
      'library': lib.toJson(),
    });

/// Lit un fichier écrit par [encodeLibraryFile] ; [FormatException] sinon.
Library decodeLibraryFile(String text) {
  try {
    final j = jsonDecode(text);
    if (j is Map<String, dynamic> && j['app'] == 'grimoire' && j['kind'] == 'bibliotheque') {
      return Library.fromJson(j['library'] as Map<String, dynamic>);
    }
  } catch (_) {}
  throw const FormatException("Ce fichier n'est pas une bibliothèque Grimoire.");
}

/// Fusionne la bibliothèque du fichier dans [local] (qui gagne les égalités).
/// `changedOnA` = livres modifiés ici par le fichier.
MergeResult mergeLibraryFile(Library local, String text) => mergeLibraries(local, decodeLibraryFile(text));
