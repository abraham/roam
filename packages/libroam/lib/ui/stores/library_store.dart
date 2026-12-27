import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/download_state.dart';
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
  final _details = <String, ValueNotifier<BookDetails?>>{};
  final _downloads = ValueNotifier<DownloadsLoaded?>(null);
  final _lastPlayed = ValueNotifier<String?>(null);
  final _updatedAt = ValueNotifier<DateTime?>(null);
  var _viewId = 0;

  ValueListenable<LibraryState> get state => _state;

  /// Asking Libro.fm for changes.
  ValueListenable<RefreshState> get refreshState => _refresh;

  /// The ISBN of the book to continue with, as of when the app was opened.
  ValueListenable<String?> get lastPlayed => _lastPlayed;

  /// When Libro.fm last said what is in the library.
  ValueListenable<DateTime?> get updatedAt => _updatedAt;

  /// Only for books in [state].
  ValueListenable<BookView> book(String isbn) => _books[isbn]!;

  ValueListenable<BookView>? find(String isbn) => _books[isbn];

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
    _send(OpenBook(isbn));
    return _details.putIfAbsent(isbn, () => ValueNotifier(null));
  }

  void showDetails(BookOpened event) =>
      _details[event.details.isbn]?.value = event.details;

  void download(String isbn) => _send(DownloadBook(isbn));

  void setFinished(String isbn, {required bool isFinished}) =>
      _send(SetFinished(isbn, isFinished: isFinished));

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
    _updatedAt.value = event.updatedAt;
    final isbns = [for (final book in event.books) book.isbn];
    if (_state.value case Success(:final data) when listEquals(data, isbns)) {
      return;
    }
    _state.value = Success(isbns);
  }

  void showBook(BookChanged event) {
    if (_books.containsKey(event.book.isbn)) _showBook(event.book);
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
  }

  void fail(EngineFailed event) {
    _state.value = Failure(event);
    _refresh.value = const Initial();
  }
}
