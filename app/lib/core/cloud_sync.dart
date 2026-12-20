import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'cloud_api.dart';
import 'library_controller.dart';
import 'merge.dart';

/// Synchro invisible avec le cloud : récupérer et fusionner ([pull]) à l'ouverture et au retour au premier plan,
/// envoyer peu après chaque modification ([markChanged]) et en quittant ([flush]).
/// Aucune erreur ne remonte : hors ligne, les changements attendent (même après un redémarrage).
class CloudSync {
  final LibraryController c;
  final CloudApi api;
  final File stateFile;
  final Duration debounce;

  static const _maxConflicts = 3;

  /// Version du cloud fusionnée en dernier (null : cloud jamais vu ou vide).
  String? _etag;

  /// Des changements locaux n'ont pas encore été envoyés.
  bool _dirty = false;

  /// Compteur de modifications : un envoi ne lève [_dirty] que si rien n'a changé pendant qu'il partait.
  int _changes = 0;

  Future<void>? _loaded;
  Future<void> _queue = Future.value();
  Future<void> _stateWrite = Future.value();
  Timer? _timer;

  CloudSync(this.c, this.api, this.stateFile, {this.debounce = const Duration(seconds: 5)});

  Future<void> _ensureLoaded() => _loaded ??= () async {
        try {
          final j = jsonDecode(await stateFile.readAsString()) as Map<String, dynamic>;
          _etag ??= j['etag'] as String?;
          _dirty = _dirty || (j['dirty'] as bool? ?? false);
        } catch (_) {}
      }();

  Future<void> _saveState() {
    final text = jsonEncode({'etag': _etag, 'dirty': _dirty});
    return _stateWrite = _stateWrite.then((_) async {
      try {
        final tmp = File('${stateFile.path}.tmp');
        await tmp.writeAsString(text, flush: true);
        await tmp.rename(stateFile.path);
      } catch (_) {}
    });
  }

  /// Une seule opération réseau à la fois.
  Future<void> _exclusive(Future<void> Function() action) {
    final run = _queue.then((_) => action());
    _queue = run.catchError((_) {});
    return run;
  }

  Future<void> pull() => _exclusive(() async {
        await _ensureLoaded();
        try {
          await _fetchAndMerge();
          if (_dirty) await _upload();
        } on CloudUnavailable {
          // Hors ligne : on réessaiera.
        }
        await _saveState();
      });

  void markChanged() {
    _changes++;
    _dirty = true;
    _ensureLoaded().then((_) => _saveState());
    _timer?.cancel();
    _timer = Timer(debounce, () => unawaited(flush()));
  }

  Future<void> flush() {
    _timer?.cancel();
    return _exclusive(() async {
      await _ensureLoaded();
      if (!_dirty) return;
      try {
        await _upload();
      } on CloudUnavailable {
        // Hors ligne : les changements restent en attente.
      }
      await _saveState();
    });
  }

  /// Récupère le cloud et le fusionne dans la bibliothèque courante. Le cloud vide ou différent de la fusion
  /// laisse [_dirty] levé pour qu'on lui envoie ce qui lui manque.
  Future<void> _fetchAndMerge() async {
    final cloud = await api.download();
    if (cloud == null) {
      _etag = null;
      _dirty = true;
      return;
    }
    // Pas d'attente entre la fusion et le remplacement : une modification faite pendant le
    // téléchargement est déjà dans c.library et entre dans la fusion.
    final m = mergeLibraries(c.library, cloud.library);
    _etag = cloud.etag;
    if (m.changedOnB > 0) _dirty = true;
    if (m.changedOnA > 0) await c.applySynced(m.merged);
  }

  Future<void> _upload() async {
    for (var attempt = 0;; attempt++) {
      final stamp = _changes;
      try {
        _etag = await api.upload(c.library, ifMatch: _etag);
        if (stamp == _changes) _dirty = false;
        return;
      } on CloudConflict {
        if (attempt >= _maxConflicts) return;
        await _fetchAndMerge();
      }
    }
  }

  void dispose() => _timer?.cancel();
}
