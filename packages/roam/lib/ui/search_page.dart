import 'package:material_ui/material_ui.dart';
import 'package:roam/ui/book_row.dart';
import 'package:roam/ui/message.dart';
import 'package:roam/ui/player_bar.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/theme.dart';
import 'package:roam/ui/time.dart';

void openSearch(BuildContext context, AppStore store) =>
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (context) => SearchPage(store)));

/// Finds books in the library while typing. Needs no network.
class SearchPage extends StatefulWidget {
  const SearchPage(this.store, {super.key});

  final AppStore store;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: TextField(
        controller: _text,
        autofocus: true,
        autocorrect: false,
        textInputAction: TextInputAction.search,
        decoration: const InputDecoration(
          // Also what screen readers say.
          hintText: 'Search your library',
          filled: false,
          border: InputBorder.none,
        ),
      ),
      actions: [
        ValueListenableBuilder(
          valueListenable: _text,
          builder: (context, text, _) => text.text.isEmpty
              ? const SizedBox.shrink()
              : IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Clear',
                  onPressed: _text.clear,
                ),
        ),
      ],
    ),
    body: SafeArea(
      top: false,
      bottom: false,
      child: ListenableBuilder(
        listenable: Listenable.merge([_text, widget.store.library.state]),
        builder: (context, _) => _results(context),
      ),
    ),
    extendBody: true,
    bottomNavigationBar: PlayerBar(widget.store),
  );

  Widget _results(BuildContext context) {
    if (_text.text.trim().isEmpty) {
      return const SingleChildScrollView(
        child: Message(
          Icons.search_rounded,
          'Find a book',
          'By its title, author, narrator, or series.',
        ),
      );
    }
    final isbns = widget.store.library.search(_text.text);
    if (isbns.isEmpty) {
      return const SingleChildScrollView(
        child: Message(
          Icons.search_off_rounded,
          'No books found',
          'This only looks in your library.',
        ),
      );
    }
    return ListView.builder(
      // Starts at the top again for other results.
      key: ValueKey(_text.text),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      itemCount: isbns.length + 1,
      itemBuilder: (context, index) => index == 0
          ? Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: pageMargin,
                vertical: 4,
              ),
              child: BookCount(isbns.length),
            )
          : BookRow(
              widget.store,
              widget.store.library.book(isbns[index - 1]),
              key: ValueKey(isbns[index - 1]),
            ),
    );
  }
}

/// How many books are in the list below. Screen readers say when it changes.
class BookCount extends StatelessWidget {
  const BookCount(this.count, {super.key});

  final int count;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      formatCount(count, 'book'),
      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}
