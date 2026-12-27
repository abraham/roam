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

  void open(int viewId) {
    _viewId = viewId;
    resend();
  }

  /// Sends all books again after something else changed them.
  void resend() => _send(_database.readBooks());

  void _send(List<StoredBook> books) {
    final viewId = _viewId;
    if (viewId == null) return;
    _emit(
      LibraryLoaded(
        viewId,
        [for (final book in books) _view(book)],
        lastPlayed: _lastPlayed(books),
        updatedAt: _database.readRefresh().updatedAt,
      ),
    );
  }

  /// Sends a book again after its download, position, or cover changed.
  void update(String isbn) {
    if (_viewId == null) return;
    if (_database.readBook(isbn) case final book?) {
      _emit(BookChanged(_view(book)));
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
      final before = _views();
      _database.writeLibrary(books, DateTime.now());
      _sync.reconcile({for (final Book(:isbn, :state) in books) isbn: ?state});
      _bookmarks.import({
        for (final Book(:isbn, :state) in books) isbn: ?state?.bookmarks,
      });
      final after = _database.readBooks();
      if (!const ListEquality<BookView>().equals(before, [
        for (final book in after) _view(book),
      ])) {
        _send(after);
      }
    });
    return problem ?? await _sync.push();
  }

  List<BookView> _views() => [
    for (final book in _database.readBooks()) _view(book),
  ];

  BookView _view(StoredBook book) =>
      bookView(book, percent: _percentOf(book.isbn));

  /// The downloaded book that was played last, unless it is finished.
  String? get lastPlayed => _lastPlayed(_database.readBooks());

  static String? _lastPlayed(List<StoredBook> books) {
    final started = [
      for (final book in books)
        if (book.progress != null && book.download?.file != null) book,
    ];
    if (started.isEmpty) return null;
    final last = started.reduce(
      (a, b) => a.progress!.listenedAt.isAfter(b.progress!.listenedAt) ? a : b,
    );
    final progress = bookView(last, percent: null).progress;
    return progress == null || progress.isFinished ? null : last.isbn;
  }
}
