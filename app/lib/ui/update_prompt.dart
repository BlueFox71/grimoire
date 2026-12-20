import 'package:flutter/material.dart';

import '../core/app_update.dart';

/// Au lancement sur le téléphone : propose la nouvelle version, une fois par version (« Plus tard » la mémorise).
class UpdatePrompt extends StatefulWidget {
  final AppUpdateService service;
  final Widget child;
  const UpdatePrompt({super.key, required this.service, required this.child});

  @override
  State<UpdatePrompt> createState() => _UpdatePromptState();
}

class _UpdatePromptState extends State<UpdatePrompt> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkAndPrompt());
  }

  Future<void> _checkAndPrompt() async {
    final s = widget.service;
    await s.check();
    final r = s.available;
    if (r == null || !await s.shouldPrompt() || !mounted) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nouvelle version disponible'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('La version ${r.version} de Grimoire est prête.'),
              if (r.notes != null) ...[const SizedBox(height: 12), ReleaseNotes(r.notes!)],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Plus tard')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Mettre à jour')),
        ],
      ),
    );
    if (!mounted) return;
    if (yes == true) {
      await _update();
    } else {
      await s.dismiss();
    }
  }

  Future<void> _update() async {
    final s = widget.service;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final progress = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('Téléchargement…'),
          content: ListenableBuilder(
            listenable: s,
            builder: (_, _) => LinearProgressIndicator(value: s.progress),
          ),
        ),
      ),
    );
    navigator.push(progress);
    final outcome = await s.update();
    if (progress.isActive) navigator.removeRoute(progress);
    final message = switch (outcome) {
      UpdateOutcome.installerOpened => null,
      UpdateOutcome.permissionDenied => 'Autorise Grimoire à installer des applis pour faire la mise à jour.',
      UpdateOutcome.failed => 'Le téléchargement a échoué, réessaie plus tard.',
    };
    if (message != null) messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Notes de version (Markdown simple de RELEASE_NOTES.md) : titres `###` et puces `-`.
class ReleaseNotes extends StatelessWidget {
  final String markdown;
  const ReleaseNotes(this.markdown, {super.key});

  static String _plain(String s) => s.replaceAll('**', '').replaceAll('__', '').trim();

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (final raw in markdown.split('\n')) {
      final line = raw.trimRight();
      if (line.trim().isEmpty) continue;
      final heading = RegExp(r'^\s*#{1,6}\s+(.*)$').firstMatch(line);
      final bullet = RegExp(r'^\s*[-*]\s+(.*)$').firstMatch(line);
      if (heading != null) {
        children.add(Padding(
          padding: EdgeInsets.only(top: children.isEmpty ? 0 : 10, bottom: 4),
          child: Text(_plain(heading.group(1)!), style: const TextStyle(fontWeight: FontWeight.w700)),
        ));
      } else if (bullet != null) {
        children.add(Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [const Text('•  '), Expanded(child: Text(_plain(bullet.group(1)!)))],
          ),
        ));
      } else {
        children.add(Padding(padding: const EdgeInsets.only(left: 14, bottom: 4), child: Text(_plain(line))));
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: children);
  }
}
