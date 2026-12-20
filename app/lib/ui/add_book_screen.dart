import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/google_books.dart';
import '../core/library_controller.dart';
import '../core/model.dart';
import 'book_form.dart';
import 'book_screen.dart';
import 'cover.dart';
import 'theme.dart';

typedef BookSearch = Future<List<BookCandidate>> Function(String query);

class AddBookScreen extends StatefulWidget {
  final BookSearch? search;
  const AddBookScreen({super.key, this.search});

  @override
  State<AddBookScreen> createState() => _AddBookScreenState();
}

class _AddBookScreenState extends State<AddBookScreen> {
  final _query = TextEditingController();
  List<BookCandidate>? _results;
  String? _error;
  bool _loading = false;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _query.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await (widget.search ?? searchBooks)(q);
      if (mounted) setState(() => _results = r);
    } on BookSearchException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _add(Book b) {
    context.read<LibraryController>().addBook(b);
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => BookScreen(bookId: b.id)));
  }

  Future<void> _manual() async {
    final d = await Navigator.push<BookDraft>(context, MaterialPageRoute(builder: (_) => const BookFormScreen()));
    if (d == null || !mounted) return;
    final now = DateTime.now().toUtc();
    final b = candidateToBook(BookCandidate(title: d.title, authors: d.authors, summary: d.summary, series: d.series), now)
      ..volume = d.volume;
    if (d.customCoverUrl != null) {
      b
        ..customCoverUrl = d.customCoverUrl
        ..updatedAt['cover'] = now
        ..userEditedAt['cover'] = now;
    }
    _add(b);
  }

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final results = _results;
    return Scaffold(
      appBar: AppBar(title: const Text('Ajouter un livre')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: TextField(
                  key: const Key('search'),
                  controller: _query,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Titre ou auteur',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward), onPressed: _search),
                  ),
                  onSubmitted: (_) => _search(),
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: TextButton.icon(onPressed: _manual, icon: const Icon(Icons.edit_outlined), label: const Text('Ajouter à la main')),
                ),
              ),
              if (_loading) const LinearProgressIndicator(),
              if (_error != null) Padding(padding: const EdgeInsets.all(16), child: Text(_error!, style: TextStyle(color: gc.muted))),
              if (results != null && results.isEmpty && _error == null)
                Padding(padding: const EdgeInsets.all(16), child: Text('Aucun résultat. Tu peux l\'ajouter à la main.', style: TextStyle(color: gc.muted))),
              if (results != null)
                Expanded(
                  child: ListView.builder(
                    itemCount: results.length,
                    itemBuilder: (context, i) {
                      final c = results[i];
                      final preview = Book(id: 'preview', title: c.title, authors: c.authors, type: 'livre', addedAt: DateTime.now())
                        ..coverUrl = c.coverUrl;
                      return ListTile(
                        leading: Cover(preview, width: 36),
                        title: Text(c.title),
                        subtitle: Text(c.authors.join(', ')),
                        onTap: () => _add(candidateToBook(c, DateTime.now().toUtc())),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
