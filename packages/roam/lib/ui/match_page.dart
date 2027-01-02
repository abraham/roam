import 'dart:async';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/model/book_view.dart';
import 'package:roam/model/catalog_book.dart';
import 'package:roam/model/fold.dart';
import 'package:roam/model/group_view.dart';
import 'package:roam/model/load_problem.dart';
import 'package:roam/model/remote_data.dart';
import 'package:roam/ui/book_row.dart';
import 'package:roam/ui/cover.dart';
import 'package:roam/ui/loading.dart';
import 'package:roam/ui/message.dart';
import 'package:roam/ui/page_bar.dart';
import 'package:roam/ui/page_route.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/theme.dart';

void openOnHardcover(BuildContext context, AppStore store, String page) =>
    _sayIfClosed(context, store.openPage(page));

/// Where the listener can get a book that they don't have.
void openOnLibroFm(BuildContext context, AppStore store, String page) =>
    _sayIfClosed(context, store.openStore(page));

/// The page of a book that the listener has.
void openOwnOnLibroFm(BuildContext context, AppStore store, BookView book) =>
    _sayIfClosed(context, store.openPage(book.page));

void _sayIfClosed(BuildContext context, Future<bool> isOpen) {
  final messenger = ScaffoldMessenger.of(context);
  unawaited(
    isOpen.then((isOpen) {
      if (isOpen || !messenger.mounted) return;
      messenger
        ..clearSnackBars()
        ..showSnackBar(const SnackBar(content: Text('This needs a browser.')));
    }),
  );
}

/// Lets the listener say which book of Hardcover one of theirs is.
void openMatch(BuildContext context, AppStore store, String isbn) {
  final book = store.library.find(isbn);
  if (book == null) return;
  openPage(context, (context) => MatchPage(store, book.value));
}

/// Shows the books that Hardcover doesn't seem to have.
void openNotFound(BuildContext context, AppStore store) =>
    openPage(context, (context) => NotFoundPage(store));

/// Lets the listener say which of their books [missing] is.
void openOwnBooks(BuildContext context, AppStore store, MissingBook missing) =>
    openPage(context, (context) => OwnBooksPage(store, missing));

/// Closes the page. The one below shows the change by itself.
void _close(BuildContext context, String text) {
  final messenger = ScaffoldMessenger.of(context);
  Navigator.of(context).pop();
  messenger
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(text)));
}

/// Which book of Hardcover one in the library is. That decides which series it is in, so
/// the listener can correct it.
class MatchPage extends StatefulWidget {
  const MatchPage(this.store, this.book, {super.key});

  final AppStore store;
  final BookView book;

  @override
  State<MatchPage> createState() => _MatchPageState();
}

class _MatchPageState extends State<MatchPage> {
  late final _text = TextEditingController(
    text: [widget.book.title, ?widget.book.authorNames.firstOrNull].join(' '),
  );

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    widget.store.catalog.endSearch();
    _text.dispose();
    super.dispose();
  }

  /// Not while typing, since Hardcover only allows so many.
  void _search() {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    widget.store.retry(
      () => widget.store.catalog.search(widget.book.isbn, text),
    );
  }

  void _choose(int? id) {
    widget.store.catalog.choose(widget.book.isbn, id);
    _close(context, 'Saved');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    extendBodyBehindAppBar: true,
    appBar: PageBar(
      title: const Text('Book on Hardcover'),
      actions: [
        IconButton(
          icon: const Icon(Icons.open_in_new_rounded),
          tooltip: 'Book on Libro.fm',
          onPressed: () => openOwnOnLibroFm(context, widget.store, widget.book),
        ),
      ],
    ),
    body: SafeArea(
      top: false,
      bottom: false,
      child: ValueListenableBuilder(
        valueListenable: widget.store.catalog.searchState,
        builder: (context, state, _) => CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            const PageStart(),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 8),
              sliver: SliverList.list(
                children: [
                  Text(
                    'Which one is “${widget.book.title}”? This decides which '
                    'series it is in.',
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _text,
                    autocorrect: false,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _search(),
                    decoration: InputDecoration(
                      labelText: 'Search Hardcover',
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.search_rounded),
                        tooltip: 'Search',
                        onPressed: _search,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ...switch (state) {
              Initial() || Pending() => const [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Loading('Searching Hardcover'),
                ),
              ],
              Failure(:final error) => [
                SliverToBoxAdapter(child: _failed(error)),
              ],
              Success(:final data) => _choices(data),
            },
            SliverPadding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom + 16,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _failed(LoadProblem problem) => Message(
    Icons.cloud_off_rounded,
    problem == LoadProblem.unreachable
        ? "Hardcover can't be reached"
        : "The search didn't work",
    problem == LoadProblem.signedOut
        ? 'Connect Hardcover in the settings first.'
        : 'Check your connection, and try again.',
    action: problem == LoadProblem.signedOut
        ? null
        : FilledButton.tonal(
            onPressed: _search,
            child: const Text('Try again'),
          ),
  );

  List<Widget> _choices(MatchChoices choices) {
    final MatchChoices(:books, :current, :isChosen) = choices;
    return [
      if (books.isEmpty)
        const SliverToBoxAdapter(
          child: Message(
            Icons.search_off_rounded,
            'No books found',
            'Try only the title, or only the author.',
          ),
        ),
      SliverList.builder(
        itemCount: books.length,
        itemBuilder: (context, index) => _Choice(
          widget.store,
          books[index],
          isCurrent: books[index].id == current,
          onTap: () => _choose(books[index].id),
        ),
      ),
      SliverList.list(
        children: [
          const Divider(),
          ListTile(
            leading: const Icon(Icons.block_rounded),
            title: const Text('None of these'),
            subtitle: const Text(
              'The book is then only in the series that Libro.fm says.',
            ),
            trailing: current == null && isChosen ? const _Current() : null,
            onTap: () => _choose(null),
          ),
          if (isChosen)
            ListTile(
              leading: const Icon(Icons.auto_fix_high_rounded),
              title: const Text('Let Roam find it'),
              subtitle: const Text('Forgets what you chose.'),
              onTap: () {
                widget.store.catalog.forget(widget.book.isbn);
                _close(context, 'Roam looks for it again');
              },
            ),
        ],
      ),
    ];
  }
}

class _Current extends StatelessWidget {
  const _Current();

  @override
  Widget build(BuildContext context) => Icon(
    Icons.check_circle_rounded,
    color: Theme.of(context).colorScheme.primary,
    semanticLabel: 'Chosen now',
  );
}

/// A book of Hardcover, with a way to look at it before choosing.
class _Choice extends StatelessWidget {
  const _Choice(
    this.store,
    this.book, {
    required this.isCurrent,
    required this.onTap,
  });

  final AppStore store;
  final CatalogBook book;
  final bool isCurrent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: _BookButton(
          cover: Cover.other(store.covers, book.coverUrl, size: 72),
          text: BookText(
            title: book.title,
            authors: book.authors,
            status: book.about,
          ),
          trailing: isCurrent ? const _Current() : null,
          onTap: onTap,
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(right: 8),
        child: IconButton(
          icon: const Icon(Icons.open_in_new_rounded),
          tooltip: 'See ${book.title} on Hardcover',
          onPressed: () => openOnHardcover(context, store, book.page),
        ),
      ),
    ],
  );
}

class _BookButton extends StatelessWidget {
  const _BookButton({
    required this.cover,
    required this.text,
    required this.onTap,
    this.trailing,
  });

  final Widget cover;
  final Widget text;
  final Widget? trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: pageMargin,
          vertical: 8,
        ),
        child: Row(
          spacing: 16,
          children: [
            cover,
            Expanded(child: text),
            ?trailing,
          ],
        ),
      ),
    ),
  );
}

/// Books in the library to choose from.
class _OwnBooks extends StatelessWidget {
  const _OwnBooks(this.store, this.isbns, {required this.onChosen});

  final AppStore store;
  final List<String> isbns;
  final ValueChanged<BookView> onChosen;

  @override
  Widget build(BuildContext context) => PageList(
    SliverList.builder(
      itemCount: isbns.length,
      itemBuilder: (context, index) {
        // One can have been removed from the library a moment ago.
        final book = store.library.find(isbns[index]);
        if (book == null) return const SizedBox.shrink();
        return ValueListenableBuilder(
          key: ValueKey(isbns[index]),
          valueListenable: book,
          builder: (context, book, _) => _BookButton(
            cover: Cover(store.covers, book, size: 72),
            text: BookText(
              title: book.title,
              authors: book.authors,
              status: '',
            ),
            onTap: () => onChosen(book),
          ),
        );
      },
    ),
  );
}

/// The books that Hardcover doesn't seem to have, to find them by hand.
class NotFoundPage extends StatelessWidget {
  const NotFoundPage(this.store, {super.key});

  final AppStore store;

  @override
  Widget build(BuildContext context) => Scaffold(
    extendBodyBehindAppBar: true,
    appBar: const PageBar(title: Text('Not found on Hardcover')),
    body: SafeArea(
      top: false,
      bottom: false,
      child: ListenableBuilder(
        listenable: Listenable.merge([
          store.catalog.count,
          store.library.state,
        ]),
        builder: (context, _) =>
            switch (store.catalog.count.value?.missing ?? const []) {
              [] => const PageOfOne(
                Message(
                  Icons.done_all_rounded,
                  'No books left',
                  'Hardcover knows all of them.',
                ),
              ),
              final isbns => _OwnBooks(
                store,
                isbns,
                onChosen: (book) => openMatch(context, store, book.isbn),
              ),
            },
      ),
    ),
  );
}

/// Which book in the library is the same as one that seems to be missing.
class OwnBooksPage extends StatefulWidget {
  const OwnBooksPage(this.store, this.missing, {super.key});

  final AppStore store;
  final MissingBook missing;

  @override
  State<OwnBooksPage> createState() => _OwnBooksPageState();
}

class _OwnBooksPageState extends State<OwnBooksPage> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  /// All books, those by the same author first, or what was searched for.
  List<String> _books() {
    final library = widget.store.library;
    if (_text.text.trim().isNotEmpty) return library.search(_text.text);
    final all = library.state.value.dataOrNull ?? const <String>[];
    final authors = {
      for (final author in widget.missing.authors.split(', ')) fold(author),
    }..remove('');
    bool isBySame(String isbn) =>
        library
            .find(isbn)
            ?.value
            .authorNames
            .any((author) => authors.contains(fold(author))) ??
        false;
    final same = {...all.where(isBySame)};
    return [...same, ...all.whereNot(same.contains)];
  }

  void _choose(BookView book) {
    widget.store.catalog.choose(book.isbn, widget.missing.id);
    _close(context, 'Saved. You can change this in the menu of the book.');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const PageBar(title: Text('Which one is it?')),
    body: SafeArea(
      top: false,
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                Text('Choose your book that is “${widget.missing.title}”.'),
                TextField(
                  controller: _text,
                  autocorrect: false,
                  textInputAction: TextInputAction.search,
                  decoration: const InputDecoration(
                    labelText: 'Search your library',
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: Listenable.merge([_text, widget.store.library.state]),
              builder: (context, _) => switch (_books()) {
                [] => const SingleChildScrollView(
                  child: Message(
                    Icons.search_off_rounded,
                    'No books found',
                    'This only looks in your library.',
                  ),
                ),
                final isbns => _OwnBooks(
                  widget.store,
                  isbns,
                  onChosen: _choose,
                ),
              },
            ),
          ),
        ],
      ),
    ),
  );
}
