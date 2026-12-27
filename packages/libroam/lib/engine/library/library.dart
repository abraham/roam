import 'package:collection/collection.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:libroam/engine/accounts/accounts.dart';
import 'package:libroam/engine/bookmarks/bookmarks.dart';
import 'package:libroam/engine/database/database.dart';
import 'package:libroam/engine/library/groups.dart';
import 'package:libroam/engine/library/views.dart';
import 'package:libroam/engine/report.dart';
import 'package:libroam/engine/sync/sync.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/chapter_view.dart';
import 'package:libroam/model/group_view.dart';
import 'package:libroam/model/load_problem.dart';
import 'package:libroam/model/messages.dart';
import 'package:librofm/librofm.dart';

/// The listener's books. Shows what the database has, and asks Libro.fm for
/// changes after that.
final class Library {
  Library(
    this._emit, {
    required this._database,
    required this._accounts,
    required this._sync,
    required this._bookmarks,
    required this._percentOf,
  });

  /// How long an answer of Libro.fm is good enough when the app is opened again.
  static const _fresh = Duration(minutes: 15);

  final void Function(EngineEvent) _emit;
  final AppDatabase _database;
  final Accounts _accounts;
  final PositionSync _sync;
  final Bookmarks _bookmarks;

  /// How much of a book is downloaded, if it is being downloaded now.
  final int? Function(String isbn) _percentOf;

  /// The latest view, if the UI asked for one.
  int? _viewId;
  var _isRefreshing = false;
  var _cancelToken = CancelToken();

  /// What the UI has, in its order, so only what is different has to be sent.
  var _sent = const <String, BookView>{};
  String? _sentLastPlayed;

  void open(int viewId) {
    _viewId = viewId;
    sendAll();
  }

  /// For a new view, or after the account was removed.
  void sendAll() {
    final viewId = _viewId;
    if (viewId == null) return;
    final books = _database.readBooks();
    _sent = _views(books);
    _sentLastPlayed = _lastPlayed(books);
    _emit(
      LibraryLoaded(
        viewId,
        [..._sent.values],
        lastPlayed: _sentLastPlayed,
        updatedAt: _database.readRefresh().updatedAt,
      ),
    );
  }

  /// Finds out what is different after something changed several books, which of them
  /// there are, or the one to continue with.
  void sendChanges() {
    final viewId = _viewId;
    if (viewId == null) return;
    final books = _database.readBooks();
    final views = _views(books);
    final lastPlayed = _lastPlayed(books);
    final changed = [
      for (final MapEntry(key: isbn, value: view) in views.entries)
        if (view != _sent[isbn]) view,
    ];
    final hasSameOrder = const IterableEquality<String>().equals(
      views.keys,
      _sent.keys,
    );
    final isSame =
        changed.isEmpty && hasSameOrder && lastPlayed == _sentLastPlayed;
    _sent = views;
    _sentLastPlayed = lastPlayed;
    if (isSame) return;
    _emit(
      LibraryChanged(
        viewId,
        books: changed,
        isbns: hasSameOrder ? null : [...views.keys],
        lastPlayed: lastPlayed,
      ),
    );
  }

  /// Sends a book again after its download, position, or cover changed.
  void update(String isbn) {
    // The UI doesn't have the others.
    final before = _sent[isbn];
    if (before == null) return;
    if (_database.readBook(isbn) case final book?) {
      final view = _view(book);
      if (view == before) return;
      _sent[isbn] = view;
      _emit(BookChanged(view));
    }
  }

  void openBook(String isbn) {
    if (_database.readDetails(isbn) case final details?) {
      _emit(BookOpened(bookDetails(isbn, details, _database.readTracks(isbn))));
    }
  }

  void openGroup(GroupId group) =>
      _emit(GroupOpened(group, groupView(group, _database.readBooks())));

  List<ChapterView> chaptersOf(String isbn) =>
      chapterViews(_database.readTracks(isbn));

  /// Does nothing without an account, or while it is refreshing already.
  Future<void> refresh({bool onlyIfStale = false}) async {
    if (_isRefreshing || !_accounts.hasAccount) return;
    if (onlyIfStale && !_isStale()) return;
    _isRefreshing = true;
    _emit(const RefreshStarted());
    LoadProblem? problem = LoadProblem.failed;
    DateTime? updatedAt;
    try {
      problem = await _refresh();
    } catch (error, stack) {
      report(error, stack);
    }
    try {
      if (problem != null) {
        _database.writeFailedRefresh(problem, DateTime.now());
      }
      updatedAt = _database.readRefresh().updatedAt;
    } catch (error, stack) {
      // Such as when the disk is full.
      report(error, stack);
    }
    _isRefreshing = false;
    // Android and the UI wait for this, whatever happened.
    _emit(RefreshEnded(problem, updatedAt: updatedAt));
  }

  /// Without this, a refresh for the next login would have to wait.
  void cancelRefresh() => _cancelToken.cancel();

  bool _isStale() {
    final (:updatedAt, :failedAt, problem: _) = _database.readRefresh();
    if (failedAt != null || updatedAt == null) return true;
    // Also if the clock was changed.
    return DateTime.now().difference(updatedAt).abs() > _fresh;
  }

  Future<LoadProblem?> _refresh() async {
    final cancelToken = _cancelToken = CancelToken();
    final problem = await _accounts.ask((client) async {
      final books = await client.library(cancelToken: cancelToken);
      // The listener can have signed out in the meantime.
      if (!_accounts.isCurrent(client)) throw const LibroFmCancelledException();
      _database.writeLibrary(books, DateTime.now());
      _sync.reconcile({for (final Book(:isbn, :state) in books) isbn: ?state});
      _bookmarks.import({
        for (final Book(:isbn, :state) in books) isbn: ?state?.bookmarks,
      });
      sendChanges();
    });
    return problem ?? await _sync.push();
  }

  Map<String, BookView> _views(List<StoredBook> books) => {
    for (final book in books) book.isbn: _view(book),
  };

  BookView _view(StoredBook book) =>
      bookView(book, percent: _percentOf(book.isbn));

  /// The downloaded book that was played last, of those that aren't finished.
  String? get lastPlayed => _lastPlayed(_database.readBooks());

  static String? _lastPlayed(List<StoredBook> books) {
    final started = [
      for (final book in books)
        if (book.progress != null && book.download?.file != null)
          if (bookView(book, percent: null).reading == Reading.inProgress) book,
    ];
    if (started.isEmpty) return null;
    return started
        .reduce(
          (a, b) =>
              a.progress!.listenedAt.isAfter(b.progress!.listenedAt) ? a : b,
        )
        .isbn;
  }
}
