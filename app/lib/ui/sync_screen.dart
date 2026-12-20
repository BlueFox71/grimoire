import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../core/file_sync.dart';
import '../core/library_controller.dart';
import '../core/merge.dart';
import '../core/sync.dart';
import 'theme.dart';

/// Lecture et écriture du fichier de synchro (remplaçables dans les tests).
class FileSyncIo {
  /// Contenu du fichier choisi, ou null si annulé.
  final Future<String?> Function() pick;

  /// Enregistre (PC) ou partage (téléphone) le fichier ; false si annulé.
  final Future<bool> Function(String fileName, String content) save;

  const FileSyncIo({required this.pick, required this.save});

  static final platform = FileSyncIo(pick: _pickPlatform, save: _savePlatform);
}

Future<String?> _pickPlatform() async {
  // Sur le téléphone, un fichier reçu par messagerie n'a pas toujours le bon type : on accepte tout
  // et on vérifie le contenu.
  final f = await openFile(
    acceptedTypeGroups: [
      Platform.isWindows ? const XTypeGroup(label: 'Bibliothèque Grimoire', extensions: ['json']) : const XTypeGroup(),
    ],
  );
  return f == null ? null : utf8.decode(await f.readAsBytes());
}

Future<bool> _savePlatform(String fileName, String content) async {
  if (Platform.isWindows) {
    final loc = await getSaveLocation(
      suggestedName: fileName,
      acceptedTypeGroups: const [XTypeGroup(label: 'Bibliothèque Grimoire', extensions: ['json'])],
    );
    if (loc == null) return false;
    await File(loc.path).writeAsString(content, flush: true);
    return true;
  }
  final file = File('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}$fileName');
  await file.writeAsString(content, flush: true);
  final r = await SharePlus.instance.share(
    ShareParams(files: [XFile(file.path, mimeType: 'application/json')], subject: 'Ma bibliothèque Grimoire'),
  );
  return r.status != ShareResultStatus.dismissed;
}

class SyncScreen extends StatelessWidget {
  final FileSyncIo? io;
  const SyncScreen({super.key, this.io});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Synchronisation')),
        body: Column(
          children: [
            Expanded(child: Platform.isWindows ? const _PcSync() : const _PhoneSync()),
            _FileSync(io ?? FileSyncIo.platform),
          ],
        ),
      );
}

/// Synchro sans réseau commun : exporter d'un côté, importer de l'autre.
class _FileSync extends StatefulWidget {
  final FileSyncIo io;
  const _FileSync(this.io);

  @override
  State<_FileSync> createState() => _FileSyncState();
}

class _FileSyncState extends State<_FileSync> {
  bool _busy = false;
  String? _message;

  Future<void> _run(Future<String?> Function(LibraryController) action) async {
    final controller = context.read<LibraryController>();
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final m = await action(controller);
      if (mounted) setState(() => _message = m);
    } catch (_) {
      if (mounted) setState(() => _message = "L'opération a échoué.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _export(LibraryController c) async {
    await c.flush();
    final now = DateTime.now();
    final ok = await widget.io.save(libraryFileName(now), encodeLibraryFile(c.library, Platform.localHostname, now));
    if (!ok) return null;
    return Platform.isWindows
        ? 'Fichier enregistré. Envoie-le au téléphone, puis importe-le dans Grimoire sur le téléphone.'
        : 'Fichier envoyé. Sur le PC, importe-le dans Grimoire.';
  }

  Future<String?> _import(LibraryController c) async {
    final text = await widget.io.pick();
    if (text == null) return null;
    await c.flush();
    final MergeResult r;
    try {
      r = mergeLibraryFile(c.library, text);
    } on FormatException catch (e) {
      return e.message;
    }
    await c.store.backup('avant-import-fichier');
    await c.replace(r.merged);
    final n = r.changedOnA;
    return n == 0
        ? 'Fichier importé : rien de nouveau.'
        : 'Fichier importé : $n livre${n > 1 ? 's' : ''} mis à jour ici.';
  }

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Divider(),
            const SizedBox(height: 8),
            Text('Sans réseau commun : par fichier', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Exporte ta bibliothèque sur un appareil, transmets le fichier (e-mail, Drive, câble…) '
              "et importe-le sur l'autre. Fais-le dans les deux sens pour que chacun ait tout.",
              textAlign: TextAlign.center,
              style: TextStyle(color: gc.muted, fontSize: 13),
            ),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _run(_export),
                  icon: const Icon(Icons.upload_file),
                  label: const Text('Exporter ma bibliothèque'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _run(_import),
                  icon: const Icon(Icons.file_open_outlined),
                  label: const Text('Importer un fichier'),
                ),
              ],
            ),
            if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
            if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!, textAlign: TextAlign.center)),
          ],
        ),
      ),
    );
  }
}

String _summary(int received, int sent) => '↓ $received reçus · ↑ $sent envoyés';

/// PC : affiche le QR code pendant 2 minutes et attend le téléphone.
class _PcSync extends StatefulWidget {
  const _PcSync();

  @override
  State<_PcSync> createState() => _PcSyncState();
}

class _PcSyncState extends State<_PcSync> {
  SyncServer? _server;
  Timer? _tick;
  int _left = 120;
  String? _message;

  Future<void> _start() async {
    final controller = context.read<LibraryController>();
    await controller.flush();
    final server = await SyncServer.start(
      current: () => controller.library,
      onMerged: (r) async {
        await controller.store.backup('avant-synchro');
        await controller.replace(r.merged);
      },
    );
    setState(() {
      _server = server;
      _left = 120;
      _message = null;
    });
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _left = (_left - 1).clamp(0, 120));
    });
    final result = await server.done;
    _tick?.cancel();
    if (!mounted) return;
    setState(() {
      _server = null;
      _message = result == null
          ? 'Temps écoulé. Relance la synchro quand le téléphone est prêt.'
          : 'Synchro terminée : ${_summary(result.changedOnA, result.changedOnB)}';
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _server?.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final server = _server;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (server == null) ...[
              Text(
                'Ouvre Grimoire sur ton téléphone, touche la synchro, puis scanne le QR code qui va s\'afficher.',
                textAlign: TextAlign.center,
                style: TextStyle(color: gc.muted),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(onPressed: _start, icon: const Icon(Icons.qr_code_2), label: const Text('Synchroniser le téléphone')),
              if (_message != null) ...[const SizedBox(height: 16), Text(_message!, textAlign: TextAlign.center)],
            ] else ...[
              if (server.payload.hosts.isEmpty)
                const Text('Aucun réseau local trouvé sur ce PC : utilise la synchro par fichier ci-dessous.', textAlign: TextAlign.center)
              else
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(12),
                  child: QrImageView(data: server.payload.encode(), size: 260),
                ),
              const SizedBox(height: 12),
              Text('Scanne ce code avec le téléphone · ${_left ~/ 60}:${(_left % 60).toString().padLeft(2, '0')}'),
              const SizedBox(height: 8),
              TextButton(onPressed: () => server.stop(), child: const Text('Annuler')),
            ],
          ],
        ),
      ),
    );
  }
}

/// Téléphone : scanne le QR code du PC puis synchronise.
class _PhoneSync extends StatefulWidget {
  const _PhoneSync();

  @override
  State<_PhoneSync> createState() => _PhoneSyncState();
}

class _PhoneSyncState extends State<_PhoneSync> {
  bool _busy = false;
  bool _scanning = false;
  String? _message;

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_busy) return;
    final raw = capture.barcodes.map((b) => b.rawValue).whereType<String>().firstOrNull;
    final payload = raw == null ? null : QrPayload.decode(raw);
    if (payload == null) return;
    final controller = context.read<LibraryController>();
    setState(() {
      _busy = true;
      _scanning = false;
    });
    try {
      await controller.flush();
      final out = await syncWithPc(payload, controller.library.copy(), Platform.localHostname);
      await controller.replace(out.merged);
      if (mounted) setState(() => _message = 'Synchro terminée : ${_summary(out.received, out.sent)}');
    } on SyncException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    if (_scanning) {
      return Stack(
        children: [
          MobileScanner(onDetect: _onDetect),
          Positioned(
            left: 16,
            right: 16,
            bottom: 24,
            child: FilledButton(onPressed: () => setState(() => _scanning = false), child: const Text('Annuler')),
          ),
        ],
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Sur le PC : Grimoire → synchro → « Synchroniser le téléphone ». Puis scanne le QR code (même Wi-Fi).',
              textAlign: TextAlign.center,
              style: TextStyle(color: gc.muted),
            ),
            const SizedBox(height: 16),
            if (_busy)
              const CircularProgressIndicator()
            else
              FilledButton.icon(
                onPressed: () => setState(() {
                  _scanning = true;
                  _message = null;
                }),
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('Scanner le QR code'),
              ),
            if (_message != null) ...[const SizedBox(height: 16), Text(_message!, textAlign: TextAlign.center)],
          ],
        ),
      ),
    );
  }
}
