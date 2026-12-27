import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/download_state.dart';
import 'package:libroam/model/fold.dart';
import 'package:libroam/model/group_view.dart';
import 'package:libroam/model/load_problem.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/model/remote_data.dart';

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

  /// The books as of the last time that they were loaded, also after the engine
  /// failed.
  var _isbns = const <String>[];
  final _filter = ValueNotifier<LibraryFilter>(everything);
  final _shown = ValueNotifier<List<String>>(const []);
  final _hasArchived = ValueNotifier(false);
  final _groups = <GroupId, ValueNotifier<GroupView?>>{};
  final _books = <String, ValueNotifier<BookView>>{};
  final _details = <String, ValueNotifier<BookDetails?>>{};

  /// The book whose details were asked for last.
  String? _detailed;
  final _downloads = ValueNotifier<DownloadsLoaded?>(null);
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

  /// Whether any book in [state] is archived.
  ValueListenable<bool> get hasArchived => _hasArchived;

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

  void setFilter(LibraryFilter filter) {
    _filter.value = filter;
    _updateShown();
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

  /// Completes when that is done.
  Future<void> refreshNow() {
    final completer = Completer<void>();
    var hasStarted = _refresh.value is Pending;
    void listen() {
      final isPending = _refresh.value is Pending;
      hasStarted = hasStarted || isPending;
      if (!hasStarted || isPending) return;
      _refresh.removeListener(listen);
      completer.complete();
    }

    _refresh.addListener(listen);
    refresh();
    return completer.future;
  }

  /// Asks for what the page of a book shows. Null until it is there.
  ValueListenable<BookDetails?> details(String isbn) {
    _detailed = isbn;
    _send(OpenBook(isbn));
    return _details.putIfAbsent(isbn, () => ValueNotifier(null));
  }

  void showDetails(BookOpened event) =>
      _details[event.details.isbn]?.value = event.details;

  /// Asks for the books of an author, for example. Null until they are there.
  ValueListenable<GroupView?> openGroup(GroupId group) {
    _send(OpenGroup(group));
    return _groups.putIfAbsent(group, () => ValueNotifier(null));
  }

  void showGroup(GroupOpened event) => _groups[event.group]?.value = event.view;

  void download(String isbn) => _send(DownloadBook(isbn));

  void setFinished(String isbn, {required bool isFinished}) =>
      _send(SetFinished(isbn, isFinished: isFinished));

  void setArchived(String isbn, {required bool isArchived}) =>
      _send(SetArchived(isbn, isArchived: isArchived));

  /// Asks for the downloads to manage. Null until they are there.
  ValueListenable<DownloadsLoaded?> openDownloads() {
    _send(const OpenDownloads());
    return _downloads;
  }

  void showDownloads(DownloadsLoaded event) => _downloads.value = event;

  void show(LibraryLoaded event) {
    if (event.viewId != _viewId) return;
    event.books.forEach(_showBook);
    _lastPlayed.value = event.lastPlayed;
    _showInProgress(event.inProgress);
    _updatedAt.value = event.updatedAt;
    _isbns = [for (final book in event.books) book.isbn];
    _state.value = Success(_isbns);
    _updateShown();
    _reopenGroups();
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
    if (canBeRegrouped) _reopenGroups();
  }

  void _showInProgress(List<String> isbns) {
    if (!listEquals(_inProgress.value, isbns)) _inProgress.value = isbns;
  }

  /// Authors and series can have other books now.
  void _reopenGroups() => _groups.keys.map(OpenGroup.new).forEach(_send);

  void showBook(BookChanged event) {
    final before = _books[event.book.isbn]?.value;
    if (before == null) return;
    _showBook(event.book);
    if (_isShown(before) != _isShown(event.book)) _updateShown();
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
    if (_details.containsKey(book.isbn) &&
        wasDownloaded != book.download is Downloaded) {
      _send(OpenBook(book.isbn));
    }
  }

  void startRefresh() => _refresh.value = const Pending();

  void endRefresh(RefreshEnded event) {
    _updatedAt.value = event.updatedAt;
    _refresh.value = switch (event) {
      RefreshEnded(:final problem?) => Failure(problem),
      _ => const Success(null),
    };
    // Libro.fm can have said something else about it.
    if (_detailed case final isbn? when event.problem == null) {
      _send(OpenBook(isbn));
    }
  }

  void fail(EngineFailed event) {
    _state.value = Failure(event);
    _refresh.value = const Initial();
  }
}
