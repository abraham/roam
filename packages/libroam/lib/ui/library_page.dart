import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/remote_data.dart';
import 'package:libroam/ui/message.dart';
import 'package:libroam/ui/settings_page.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:material_ui/material_ui.dart';

/// The home page.
class LibraryPage extends StatelessWidget {
  const LibraryPage(this.store, {super.key});

  final AppStore store;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Library'),
      actions: [
        IconButton(
          icon: const Icon(Icons.settings_outlined),
          tooltip: 'Settings',
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (context) => const SettingsPage()),
          ),
        ),
      ],
    ),
    body: SafeArea(
      top: false,
      bottom: false,
      child: ValueListenableBuilder(
        valueListenable: store.library.state,
        builder: (context, state, _) => switch (state) {
          Initial() => const SizedBox.shrink(),
          Pending() => const Center(
            child: LoadingIndicator(semanticsLabel: 'Loading library'),
          ),
          Success(data: []) => const Message(
            Icons.menu_book_outlined,
            'No books yet',
            'Your Libro.fm audiobooks will be here.',
          ),
          Success(:final data) => _Books(data),
          Failure(:final error) => Message(
            Icons.error_outline,
            'LibroAM stopped working',
            'Restart it to see your library. (${error.reason})',
            action: FilledButton(
              onPressed: store.restart,
              child: const Text('Restart'),
            ),
          ),
        },
      ),
    ),
  );
}

class _Books extends StatelessWidget {
  const _Books(this.books);

  final List<BookView> books;

  @override
  Widget build(BuildContext context) => ListView.builder(
    padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
    itemCount: books.length,
    itemBuilder: (context, index) {
      final BookView(:title, :authors, :isbn) = books[index];
      return ListTile(
        key: ValueKey(isbn),
        title: Text(title),
        subtitle: authors.isEmpty ? null : Text(authors),
      );
    },
  );
}
