import 'package:flutter/material.dart';

import '../core/model.dart';
import 'cover.dart';
import 'cover_picker.dart';

/// Ce que Jules a saisi dans le formulaire d'un livre ajouté à la main.
class BookDraft {
  final String title;
  final List<String> authors;
  final String? series;
  final num? volume;
  final String? summary;
  final String? customCoverUrl;
  const BookDraft({
    required this.title,
    required this.authors,
    this.series,
    this.volume,
    this.summary,
    this.customCoverUrl,
  });
}

/// Formulaire d'un livre : création à la main, ou modification ([initial]) d'un livre ajouté à la main.
class BookFormScreen extends StatefulWidget {
  final Book? initial;
  const BookFormScreen({super.key, this.initial});

  @override
  State<BookFormScreen> createState() => _BookFormScreenState();
}

class _BookFormScreenState extends State<BookFormScreen> {
  late final _title = TextEditingController(text: widget.initial?.title);
  late final _author = TextEditingController(text: widget.initial?.authors.join(', '));
  late final _series = TextEditingController(text: widget.initial?.series);
  late final _volume = TextEditingController(text: _volumeText(widget.initial?.volume));
  late final _summary = TextEditingController(text: widget.initial?.summary);
  late String? _cover = widget.initial?.customCoverUrl;

  /// Tome : un nombre fini (« 2 », « 1,5 »), sinon rien.
  static num? _parseVolume(String text) {
    final v = num.tryParse(text.trim().replaceAll(',', '.'));
    return v != null && v.isFinite ? v : null;
  }

  static String _volumeText(num? v) => v == null ? '' : (v % 1 == 0 ? v.toInt().toString() : v.toString());

  @override
  void dispose() {
    for (final c in [_title, _author, _series, _volume, _summary]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _chooseCover() async {
    final choice = await chooseCover(context, hasCustom: _cover != null, hasOriginal: widget.initial?.coverUrl != null);
    if (choice != null && mounted) setState(() => _cover = choice.url);
  }

  void _submit() {
    final t = _title.text.trim();
    if (t.isEmpty) return;
    String? opt(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    Navigator.pop(
      context,
      BookDraft(
        title: t,
        authors: [for (final a in _author.text.split(',')) if (a.trim().isNotEmpty) a.trim()],
        series: opt(_series),
        volume: _parseVolume(_volume.text),
        summary: opt(_summary),
        customCoverUrl: _cover,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.initial != null;
    final preview = Book(id: 'preview', title: _title.text, authors: const [], type: 'livre', addedAt: DateTime.now())
      ..coverUrl = widget.initial?.coverUrl
      ..customCoverUrl = _cover;
    return Scaffold(
      appBar: AppBar(title: Text(editing ? 'Modifier le livre' : 'Nouveau livre')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  GestureDetector(onTap: _chooseCover, child: Cover(preview, width: 90)),
                  const SizedBox(width: 16),
                  OutlinedButton.icon(
                    onPressed: _chooseCover,
                    icon: const Icon(Icons.image_outlined),
                    label: const Text('Couverture'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('manual-title'),
                controller: _title,
                autofocus: !editing,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Titre'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('manual-author'),
                controller: _author,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Auteur ou autrice', helperText: 'Plusieurs : sépare-les par une virgule'),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('manual-series'),
                      controller: _series,
                      decoration: const InputDecoration(labelText: 'Série'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 90,
                    child: TextField(
                      key: const Key('manual-volume'),
                      controller: _volume,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Tome'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('manual-summary'),
                controller: _summary,
                minLines: 3,
                maxLines: 10,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Résumé', alignLabelWithHint: true),
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(onPressed: _submit, child: Text(editing ? 'Enregistrer' : 'Créer la fiche')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
