import 'package:flutter/foundation.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/load_problem.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/model/remote_data.dart';

/// The ISBNs of the books, in the order to show them.
typedef LibraryState = RemoteData<List<String>, EngineFailed>;
typedef RefreshState = RemoteData<void, LoadProblem>;

/// The books in the library. Each has its own listenable, so a change of one
/// doesn't rebuild the others.
final class LibraryStore {
  LibraryStore(this._send);

  final void Function(Command) _send;
  final _state = ValueNotifier<LibraryState>(const Initial());
  final _refresh = ValueNotifier<RefreshState>(const Initial());
  final _books = <String, ValueNotifier<BookView>>{};
  var _viewId = 0;

  ValueListenable<LibraryState> get state => _state;

  /// Asking Libro.fm for changes.
  ValueListenable<RefreshState> get refreshState => _refresh;

  /// Only for books in [state].
  ValueListenable<BookView> book(String isbn) => _books[isbn]!;

  void open() {
    _state.value = const Pending();
    _send(OpenLibrary(++_viewId));
  }

  void refresh() => _send(const RefreshLibrary());

  void download(String isbn) => _send(DownloadBook(isbn));

  void show(LibraryLoaded event) {
    if (event.viewId != _viewId) return;
    for (final book in event.books) {
      _books.putIfAbsent(book.isbn, () => ValueNotifier(book)).value = book;
    }
    final isbns = [for (final book in event.books) book.isbn];
    if (_state.value case Success(:final data) when listEquals(data, isbns)) {
      return;
    }
    _state.value = Success(isbns);
  }

  void showBook(BookChanged event) =>
      _books[event.book.isbn]?.value = event.book;

  void startRefresh() => _refresh.value = const Pending();

  void endRefresh(RefreshEnded event) => _refresh.value = switch (event) {
    RefreshEnded(:final problem?) => Failure(problem),
    _ => const Success(null),
  };

  void fail(EngineFailed event) {
    _state.value = Failure(event);
    _refresh.value = const Initial();
  }
}
