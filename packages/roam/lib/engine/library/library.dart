import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:librofm/librofm.dart';
import 'package:roam/engine/accounts/accounts.dart';
import 'package:roam/engine/bookmarks/bookmarks.dart';
import 'package:roam/engine/catalog/catalog.dart';
import 'package:roam/engine/database/database.dart';
import 'package:roam/engine/library/groups.dart';
import 'package:roam/engine/library/order.dart';
import 'package:roam/engine/library/views.dart';
import 'package:roam/engine/report.dart';
import 'package:roam/engine/sync/sync.dart';
import 'package:roam/model/book_view.dart';
import 'package:roam/model/chapter_view.dart';
import 'package:roam/model/download_state.dart';
import 'package:roam/model/group_view.dart';
import 'package:roam/model/load_problem.dart';
import 'package:roam/model/messages.dart';

/// The listener's books. Shows what the database has, and asks Libro.fm for
/// changes after that.
final class Library {
  Library(
    this._emit, {
    required this._database,
    required this._accounts,
    required this._sync,
    required this._bookmarks,
    required this._catalog,
    required this._percentOf,
    required this._onUpdated,
  });

  /// How long an answer of Libro.fm is good enough when the app is opened again.
  static const _fresh = Duration(minutes: 15);

  /// How many books in progress the UI gets, which shows them side by side.
  static const _maxInProgress = 20;

  final void Function(EngineEvent) _emit;
  final AppDatabase _database;
  final Accounts _accounts;
  final PositionSync _sync;
  final Bookmarks _bookmarks;
  final Catalog _catalog;

  /// How much of a book is downloaded, if it is being downloaded now.
  final int? Function(String isbn) _percentOf;

  /// Called after Libro.fm said what is in the library.
  final void Function() _onUpdated;

  /// The latest view, if the UI asked for one.
  int? _viewId;
  var _isRefreshing = false;
  var _cancelToken = CancelToken();

  /// What the UI has, in its order, so only what is different has to be sent.
  var _sent = const <String, BookView>{};
  String? _sentLastPlayed;
  var _sentInProgress = const <String>[];
  var _sentWishlist = const <WishedBook>[];

  /// The book that was listened to since the order was sent.
  String? _listened;

  void open(int viewId) {
    _viewId = viewId;
    sendAll();
  }

  /// For a new view, or after the account was removed.
  void sendAll() {
    final viewId = _viewId;
    if (viewId == null) return;
    _emit(WishlistChanged(_sentWishlist = _readWishlist()));
    final books = _readInOrder();
    final started = _started(books);
    _sent = _views(books);
    _sentLastPlayed = _lastPlayed(started);
    _listened = null;
    _sentInProgress = _inProgress(started);
    _emit(
      LibraryLoaded(
        viewId,
        [..._sent.values],
        lastPlayed: _sentLastPlayed,
        inProgress: _sentInProgress,
        updatedAt: _database.readRefresh().updatedAt,
      ),
    );
  }

  /// Finds out what is different after something changed several books, which of them
  /// there are, or the one to continue with.
  void sendChanges() {
    final viewId = _viewId;
    if (viewId == null) return;
    final books = _readInOrder();
    final started = _started(books);
    final views = _views(books);
    final lastPlayed = _lastPlayed(started);
    final inProgress = _inProgress(started);
    final changed = [
      for (final MapEntry(key: isbn, value: view) in views.entries)
        if (view != _sent[isbn]) view,
    ];
    final hasSameOrder = const IterableEquality<String>().equals(
      views.keys,
      _sent.keys,
    );
    final isSame =
        changed.isEmpty &&
        hasSameOrder &&
        lastPlayed == _sentLastPlayed &&
        const ListEquality<String>().equals(inProgress, _sentInProgress);
    _sent = views;
    _sentLastPlayed = lastPlayed;
    _listened = null;
    _sentInProgress = inProgress;
    if (isSame) return;
    _emit(
      LibraryChanged(
        viewId,
        books: changed,
        isbns: hasSameOrder ? null : [...views.keys],
        lastPlayed: lastPlayed,
        inProgress: inProgress,
      ),
    );
  }

  List<WishedBook> _readWishlist() => [
    ..._database.readWishlist().map(wishedBook),
  ];

  /// Also after the library changed, since what the listener has isn't on it.
  void _sendWishlist() {
    if (_viewId == null) return;
    final books = _readWishlist();
    if (const ListEquality<WishedBook>().equals(books, _sentWishlist)) return;
    _emit(WishlistChanged(_sentWishlist = books));
  }

  List<StoredBook> _readInOrder() =>
      inOrder(_database.readBooks(), _database.readSettings().sort);

  static List<String> _inProgress(List<StoredBook> started) => [
    for (final book in started.take(_maxInProgress)) book.isbn,
  ];

  /// Sends a book again after the listener moved in it. Playing another one than before
  /// also changes the order of those that were played.
  void updateListened(String isbn) {
    if (isbn == _listened) return update(isbn);
    sendChanges();
    _listened = isbn;
  }

  /// Sends a book again after its download, position, or cover changed.
  void update(String isbn) {
    // The UI doesn't have the others.
    final before = _sent[isbn];
    if (before == null) return;
    if (_database.readBook(isbn) case final book?) {
      final view = _view(book);
      if (view == before) return;
      // Then it can be another one that is in progress, or to continue with.
      if (view.reading != before.reading ||
          view.isArchived != before.isArchived ||
          view.download is Downloaded != before.download is Downloaded) {
        return sendChanges();
      }
      _sent[isbn] = view;
      _emit(BookChanged(view));
    }
  }

  void openBook(String isbn) => _emit(
    BookOpened(switch (_database.readDetails(isbn)) {
      final details? => bookDetails(
        isbn,
        details,
        _database.readTracks(isbn),
        place: details.series == null
            ? _database.readPlaces()[isbn]?.firstWhereOrNull(
                (place) => !place.isCompilation,
              )
            : null,
      ),
      // Such as after the account was removed.
      null => BookDetails(isbn: isbn),
    }),
  );

  /// A series or an author can come again, once more is known about it.
  Future<void>? openGroup(GroupId group) {
    final open = switch (group.kind) {
      GroupKind.series => _catalog.openSeries,
      GroupKind.author => _catalog.openAuthor,
      GroupKind.narrator || GroupKind.genre || GroupKind.publisher => null,
    };
    if (open == null) {
      _emit(GroupOpened(group, groupView(group, _booksOf(group))));
      return null;
    }
    return open(
      group.name,
      readGroup: () => _booksOf(group),
      show: (whole, [sections]) => _emit(
        GroupOpened(
          group,
          GroupView(
            sections ?? groupView(group, _booksOf(group)).sections,
            whole: whole,
          ),
        ),
      ),
    );
  }

  List<StoredBook> _booksOf(GroupId group) => booksOf(
    group,
    _readInOrder(),
    names: switch (group.kind) {
      GroupKind.genre => _database.readGenres(),
      GroupKind.publisher => _database.readPublishers(),
      GroupKind.series => {
        for (final MapEntry(key: isbn, value: places)
            in _database.readPlaces().entries)
          isbn: [for (final place in places) place.name],
      },
      _ => const {},
    },
  );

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
        _database.writeFailedRefresh(problem, clock.now());
      }
      updatedAt = _database.readRefresh().updatedAt;
    } catch (error, stack) {
      // Such as when the disk is full.
      report(error, stack);
    }
    _isRefreshing = false;
    // Android and the UI wait for this, whatever happened.
    _emit(RefreshEnded(problem, updatedAt: updatedAt));
    if (problem == null) _onUpdated();
  }

  /// Without this, a refresh for the next login would have to wait.
  void cancelRefresh() => _cancelToken.cancel();

  bool _isStale() {
    final (:updatedAt, :failedAt, problem: _) = _database.readRefresh();
    if (failedAt != null || updatedAt == null) return true;
    // Also if the clock was changed.
    return clock.now().difference(updatedAt).abs() > _fresh;
  }

  Future<LoadProblem?> _refresh() async {
    final cancelToken = _cancelToken = CancelToken();
    final problem = await _accounts.ask((client) async {
      final books = await client.library(cancelToken: cancelToken);
      // The listener can have signed out in the meantime.
      if (!_accounts.isCurrent(client)) throw const LibroFmCancelledException();
      _database.writeLibrary(books, clock.now());
      _sync.reconcile({for (final Book(:isbn, :state) in books) isbn: ?state});
      _bookmarks.import({
        for (final Book(:isbn, :state) in books) isbn: ?state?.bookmarks,
      });
      sendChanges();
      _sendWishlist();
      await _refreshWishlist(client, cancelToken);
    });
    return problem ?? await _sync.push();
  }

  /// The library is up to date without it, so the one from before stays if this fails.
  Future<void> _refreshWishlist(
    LibroFmClient client,
    CancelToken cancelToken,
  ) async {
    final List<Book> books;
    try {
      books = await client.wishlist(cancelToken: cancelToken);
    } on LibroFmException catch (error, stack) {
      switch (error) {
        case LibroFmUnauthorizedException() || LibroFmCancelledException():
          rethrow;
        case LibroFmNetworkException():
          return;
        default:
          return report(error, stack);
      }
    }
    if (!_accounts.isCurrent(client)) throw const LibroFmCancelledException();
    _database.writeWishlist(books);
    _sendWishlist();
  }

  Map<String, BookView> _views(List<StoredBook> books) => {
    for (final book in books) book.isbn: _view(book),
  };

  BookView _view(StoredBook book) =>
      bookView(book, percent: _percentOf(book.isbn));

  /// The downloaded book that was played last, of those that aren't finished.
  String? get lastPlayed => _lastPlayed(_started(_database.readBooks()));

  static String? _lastPlayed(List<StoredBook> started) =>
      started.firstWhereOrNull((book) => book.download?.file != null)?.isbn;

  /// The books that aren't finished or archived, the one that was played last first.
  static List<StoredBook> _started(List<StoredBook> books) => [
    for (final book in books)
      if (!book.isArchived)
        if (progressView(book) case BookProgress(isFinished: false)) book,
  ].sorted((a, b) => b.progress!.listenedAt.compareTo(a.progress!.listenedAt));
}
