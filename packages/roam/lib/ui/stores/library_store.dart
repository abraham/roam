import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:roam/model/book_view.dart';
import 'package:roam/model/download_state.dart';
import 'package:roam/model/fold.dart';
import 'package:roam/model/group_view.dart';
import 'package:roam/model/load_problem.dart';
import 'package:roam/model/messages.dart';
import 'package:roam/model/remote_data.dart';
import 'package:roam/ui/stores/questions.dart';

/// The ISBNs of the books, in the order to show them.
typedef LibraryState = RemoteData<List<String>, EngineFailed>;
typedef RefreshState = RemoteData<void, LoadProblem>;

/// Which books to show. Null, or false for [isDownloaded], for all. Archived books are
/// only shown on their own.
typedef LibraryFilter = ({
  bool isDownloaded,
  Reading? reading,
  bool isArchived,
});

/// The books in the library. Each has its own listenable, so a change of one
/// doesn't rebuild the others.
final class LibraryStore {
  LibraryStore(this._send);

  final void Function(Command) _send;
  final _state = ValueNotifier<LibraryState>(const Initial());
  final _refresh = ValueNotifier<RefreshState>(const Initial());

  /// Who waits for the end of a refresh.
  final _refreshing = <Completer<void>>[];

  /// The books as of the last time that they were loaded, also after the engine
  /// failed.
  var _isbns = const <String>[];
  final _filter = ValueNotifier<LibraryFilter>(everything);
  final _shown = ValueNotifier<List<String>>(const []);
  final _wishlist = ValueNotifier<List<WishedBook>>(const []);
  final _showsWishlist = ValueNotifier(false);
  final _hasArchived = ValueNotifier(false);
  final _archivedDownloads = ValueNotifier<List<String>>(const []);
  final _books = <String, ValueNotifier<BookView>>{};

  /// What the pages of books show, by ISBN.
  late final details = Questions<String, BookDetails>(
    (isbn) => _send(OpenBook(isbn)),
  );

  /// The books of authors, for example.
  late final groups = Questions<GroupId, GroupView>(
    (group) => _send(OpenGroup(group)),
  );

  /// The downloads to manage. There is only one list of them.
  late final downloads = Questions<(), DownloadsLoaded>(
    (_) => _send(const OpenDownloads()),
  );
  final _lastPlayed = ValueNotifier<String?>(null);
  final _inProgress = ValueNotifier<List<String>>(const []);
  final _updatedAt = ValueNotifier<DateTime?>(null);
  var _viewId = 0;

  /// Except for what is archived.
  static const LibraryFilter everything = (
    isDownloaded: false,
    reading: null,
    isArchived: false,
  );

  ValueListenable<LibraryState> get state => _state;

  ValueListenable<LibraryFilter> get filter => _filter;

  /// The books in [state] that [filter] lets through.
  ValueListenable<List<String>> get shown => _shown;

  /// What the listener would like to have, in Libro.fm's order.
  ValueListenable<List<WishedBook>> get wishlist => _wishlist;

  /// Whether to show [wishlist] instead of the library.
  ValueListenable<bool> get showsWishlist => _showsWishlist;

  /// Whether not all of the library is shown.
  bool get isFiltered => _showsWishlist.value || _filter.value != everything;

  /// Tells when [isFiltered] can be different.
  late final Listenable filterChanges = Listenable.merge([
    _filter,
    _showsWishlist,
  ]);

  /// Whether any book in [state] is archived.
  ValueListenable<bool> get hasArchived => _hasArchived;

  /// The ISBNs of the archived books that are downloaded, such as after archiving them on
  /// another device.
  ValueListenable<List<String>> get archivedDownloads => _archivedDownloads;

  /// Asking Libro.fm for changes.
  ValueListenable<RefreshState> get refreshState => _refresh;

  /// The ISBN of the book to continue with.
  ValueListenable<String?> get lastPlayed => _lastPlayed;

  /// The ISBNs of the books to go on with, the one that was played last first.
  ValueListenable<List<String>> get inProgress => _inProgress;

  /// When Libro.fm last said what is in the library.
  ValueListenable<DateTime?> get updatedAt => _updatedAt;

  /// Only for books in [state].
  ValueListenable<BookView> book(String isbn) => _books[isbn]!;

  ValueListenable<BookView>? find(String isbn) => _books[isbn];

  /// Also goes back from [wishlist] to the library.
  void setFilter(LibraryFilter filter) {
    _showsWishlist.value = false;
    _filter.value = filter;
    _updateShown();
  }

  /// Its books have nothing else that can be filtered.
  void showWishlist() {
    setFilter(everything);
    _showsWishlist.value = true;
  }

  void _updateShown() {
    if (_state.value case Success(:final data)) {
      _hasArchived.value = data.any((isbn) => _books[isbn]!.value.isArchived);
    }
    final shown = switch (_state.value) {
      Success(:final data) => [
        for (final isbn in data)
          if (_isShown(_books[isbn]!.value)) isbn,
      ],
      // They stay until there are others, such as after the engine was restarted.
      _ => _shown.value,
    };
    if (!listEquals(_shown.value, shown)) _shown.value = shown;
  }

  void _updateArchivedDownloads() {
    final isbns = [
      for (final isbn in _isbns)
        if (_isArchivedDownload(_books[isbn]!.value)) isbn,
    ];
    if (!listEquals(_archivedDownloads.value, isbns)) {
      _archivedDownloads.value = isbns;
    }
  }

  static bool _isArchivedDownload(BookView book) =>
      book.isArchived && book.download is Downloaded;

  bool _isShown(BookView book) =>
      book.isArchived == _filter.value.isArchived && fits(_filter.value, book);

  /// Whether [filter] lets a book through where the archived ones are among the others.
  static bool fits(LibraryFilter filter, BookView book) {
    final (:isDownloaded, :reading, :isArchived) = filter;
    return (!isArchived || book.isArchived) &&
        (!isDownloaded || book.download is Downloaded) &&
        (reading == null || book.reading == reading);
  }

  /// The books that have every word of [query] somewhere, the archived ones last.
  List<String> search(String query) {
    final words = fold(query).split(' ');
    if (words.first.isEmpty) return const [];
    final found = [
      for (final isbn in _isbns)
        if (_books[isbn]!.value case final book
            when words.every(book.searchText.contains))
          book,
    ];
    return [
      for (final isArchived in const [false, true])
        for (final book in found)
          if (book.isArchived == isArchived) book.isbn,
    ];
  }

  void open() {
    _state.value = const Pending();
    _send(OpenLibrary(++_viewId));
  }

  void refresh({bool onlyIfStale = false}) =>
      _send(RefreshLibrary(onlyIfStale: onlyIfStale));

  /// Completes when that is done, or can't be done.
  Future<void> refreshNow() {
    final completer = Completer<void>();
    _refreshing.add(completer);
    refresh();
    return completer.future;
  }

  void _endWaiting() {
    for (final completer in _refreshing) {
      completer.complete();
    }
    _refreshing.clear();
  }

  void download(String isbn) => _send(DownloadBook(isbn));

  void setFinished(String isbn, {required bool isFinished}) =>
      _send(SetFinished(isbn, isFinished: isFinished));

  void setArchived(String isbn, {required bool isArchived}) =>
      _send(SetArchived(isbn, isArchived: isArchived));

  void show(LibraryLoaded event) {
    if (event.viewId != _viewId) return;
    event.books.forEach(_showBook);
    _lastPlayed.value = event.lastPlayed;
    _showInProgress(event.inProgress);
    _updatedAt.value = event.updatedAt;
    _isbns = [for (final book in event.books) book.isbn];
    // Such as those of an account that was removed.
    final all = _isbns.toSet();
    _books.removeWhere((isbn, _) => !all.contains(isbn));
    _state.value = Success(_isbns);
    _updateShown();
    _updateArchivedDownloads();
    groups.askAllAgain();
  }

  void change(LibraryChanged event) {
    if (event.viewId != _viewId) return;
    // The search text has the names of authors and series.
    final canBeRegrouped =
        event.isbns != null ||
        event.books.any(
          (book) => book.searchText != _books[book.isbn]?.value.searchText,
        );
    event.books.forEach(_showBook);
    _lastPlayed.value = event.lastPlayed;
    _showInProgress(event.inProgress);
    if (event.isbns case final isbns?) {
      _isbns = isbns;
      _state.value = Success(isbns);
    }
    _updateShown();
    _updateArchivedDownloads();
    // Authors and series can have other books now.
    if (canBeRegrouped) groups.askAllAgain();
  }

  void _showInProgress(List<String> isbns) {
    if (!listEquals(_inProgress.value, isbns)) _inProgress.value = isbns;
  }

  void changeWishlist(WishlistChanged event) {
    if (listEquals(_wishlist.value, event.books)) return;
    _wishlist.value = event.books;
    // They say what is on it.
    groups.askAllAgain();
  }

  void showBook(BookChanged event) {
    final before = _books[event.book.isbn]?.value;
    if (before == null) return;
    _showBook(event.book);
    if (_isShown(before) != _isShown(event.book)) _updateShown();
    if (_isArchivedDownload(before) != _isArchivedDownload(event.book)) {
      _updateArchivedDownloads();
    }
  }

  void _showBook(BookView book) {
    final before = _books[book.isbn];
    if (before == null) {
      _books[book.isbn] = ValueNotifier(book);
      return;
    }
    final wasDownloaded = before.value.download is Downloaded;
    before.value = book;
    // Only a downloaded book has chapters.
    if (wasDownloaded != book.download is Downloaded) {
      details.askAgain(book.isbn);
    }
  }

  void startRefresh() => _refresh.value = const Pending();

  void endRefresh(RefreshEnded event) {
    _updatedAt.value = event.updatedAt;
    _refresh.value = switch (event) {
      RefreshEnded(:final problem?) => Failure(problem),
      _ => const Success(null),
    };
    _endWaiting();
    // Libro.fm can have said something else about them.
    if (event.problem == null) details.askAllAgain();
  }

  /// Does nothing if the library was asked for again since.
  void failToOpen(int viewId, String reason) {
    if (viewId == _viewId) fail(EngineFailed(reason));
  }

  void fail(EngineFailed event) {
    _state.value = Failure(event);
    _refresh.value = const Initial();
    _endWaiting();
    final problem = EngineProblem(event.reason);
    details.failAll(problem);
    groups.failAll(problem);
    downloads.failAll(problem);
  }

  /// After the engine was restarted.
  void askAllAgain() {
    details.askAllAgain();
    groups.askAllAgain();
    downloads.askAllAgain();
  }
}
