import 'package:collection/collection.dart';
import 'package:libroam/engine/accounts/accounts.dart';
import 'package:libroam/engine/database/database.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/download_state.dart';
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
    required this._percentOf,
  });

  final void Function(EngineEvent) _emit;
  final AppDatabase _database;
  final Accounts _accounts;

  /// How much of a book is downloaded, if it is being downloaded now.
  final int? Function(String isbn) _percentOf;

  /// The latest view, if the UI asked for one.
  int? _viewId;
  var _isRefreshing = false;

  void open(int viewId) {
    _viewId = viewId;
    resend();
  }

  /// Sends all books again after something else changed them.
  void resend() {
    if (_viewId case final viewId?) _emit(LibraryLoaded(viewId, _views()));
  }

  /// Sends a book again after its download changed.
  void update(String isbn) {
    if (_viewId == null) return;
    if (_database.readBook(isbn) case final book?) {
      _emit(BookChanged(_view(book)));
    }
  }

  /// Does nothing without an account, or while it is refreshing already.
  Future<void> refresh() async {
    if (_isRefreshing || !_accounts.hasAccount) return;
    _isRefreshing = true;
    _emit(const RefreshStarted());
    LoadProblem? problem = LoadProblem.failed;
    try {
      problem = await _refresh();
    } finally {
      _isRefreshing = false;
      _emit(RefreshEnded(problem));
    }
  }

  Future<LoadProblem?> _refresh() async {
    final client = await _accounts.client();
    if (client == null) return LoadProblem.signedOut;
    final List<Book> books;
    try {
      books = await client.library();
    } on LibroFmUnauthorizedException {
      await _accounts.reject(client);
      return LoadProblem.signedOut;
    } on LibroFmNetworkException {
      return LoadProblem.unreachable;
    } on LibroFmBlockedException {
      return LoadProblem.refused;
    } on LibroFmException {
      return LoadProblem.failed;
    }

    final before = _views();
    _database.writeLibrary([
      for (final Book(:isbn, :title, :authors) in books)
        (isbn: isbn, title: title, authors: authors),
    ]);
    final after = _views();
    if (_viewId case final viewId?
        when !const ListEquality<BookView>().equals(before, after)) {
      _emit(LibraryLoaded(viewId, after));
    }
    return null;
  }

  List<BookView> _views() => [
    for (final book in _database.readBooks()) _view(book),
  ];

  BookView _view(StoredBook book) => BookView(
    isbn: book.isbn,
    title: book.title,
    authors: book.authors.join(', '),
    download: switch (book.download) {
      null => const NotDownloaded(),
      (status: DownloadStatus.done, problem: _, validator: _, file: _) =>
        const Downloaded(),
      (status: DownloadStatus.failed, :final problem, validator: _, file: _) =>
        DownloadFailed(problem ?? DownloadProblem.failed),
      (status: DownloadStatus.queued, problem: _, validator: _, file: _) =>
        switch (_percentOf(book.isbn)) {
          final percent? => Downloading(percent),
          null => const DownloadWaiting(),
        },
    },
  );
}
