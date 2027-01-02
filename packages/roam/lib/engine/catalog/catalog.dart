import 'dart:async';

import 'package:clock/clock.dart';
import 'package:hardcover/hardcover.dart';
import 'package:librofm/librofm.dart' show LibroFmNetworkException;
import 'package:roam/engine/accounts/accounts.dart' show TokenStore;
import 'package:roam/engine/catalog/author.dart';
import 'package:roam/engine/catalog/connection.dart';
import 'package:roam/engine/catalog/match.dart';
import 'package:roam/engine/catalog/missing.dart';
import 'package:roam/engine/catalog/series.dart';
import 'package:roam/engine/catalog/store.dart';
import 'package:roam/engine/database/database.dart';
import 'package:roam/engine/report.dart';
import 'package:roam/model/catalog_book.dart';
import 'package:roam/model/group_names.dart';
import 'package:roam/model/group_view.dart';
import 'package:roam/model/load_problem.dart';
import 'package:roam/model/messages.dart';
import 'package:roam/model/remote_data.dart';

/// Shows all books of a series or an author, or says why there are only those that the
/// listener has.
typedef ShowWhole = void Function(
  WholeGroup whole, [
  List<GroupSection>? sections,
]);

/// What Hardcover knows about the books in the library, if the listener connected an
/// account there.
///
/// Libro.fm decides which books there are. This finds out which ones of Hardcover those are,
/// and which others are in the same series or by the same author. It keeps that for when there is no network.
final class Catalog {
  /// Can't connect anything if [clientId] is empty.
  Catalog(
    this._emit, {
    required this._database,
    required String clientId,
    required TokenStore tokens,
    required TokenStore signIn,
    required Dio dio,
  }) : _store = Store(dio, database: _database) {
    _connection = Connection(
      _emit,
      clientId: clientId,
      tokens: tokens,
      signIn: signIn,
      dio: dio,
      onConnected: () => unawaited(lookUp()),
    );
  }

  /// How long an answer is good enough. New books can take a while to be there.
  static const _fresh = Connection.isExpired
      ? Duration.zero
      : Duration(days: 30);

  /// Between two searches, which are two requests each. The limit is 60 per minute, and
  /// the other apps of the listener need some of it too.
  static const _pause = Duration(seconds: 3);

  /// Three requests. What comes after these has hardly any readers, even for Stephen King.
  static const _maxAuthorBooks = 300;

  final void Function(EngineEvent) _emit;
  final AppDatabase _database;
  late final Connection _connection;
  final Store _store;

  /// Of what is running, if anything.
  CancelToken? _running;

  /// Whether there can be more to find since that started.
  var _isAskedAgain = false;

  /// Of the latest search for a book to choose.
  var _searchToken = CancelToken();

  /// What that found, by ID.
  var _found = const <int, HardcoverBook>{};

  /// The series and authors that are asked for now.
  final _asking = <Object, Future<LoadProblem?>>{};
  var _openToken = CancelToken();

  void start() => _connection.start();

  Future<void> connect() => _connection.connect();

  Future<void> finish(String redirect) => _connection.finish(redirect);

  /// Also forgets what came from there, but not what the listener chose.
  Future<void> disconnect() async {
    _running?.cancel();
    _running = null;
    _searchToken.cancel();
    _openToken.cancel();
    _openToken = CancelToken();
    _asking.clear();
    await _connection.disconnect();
    _database.deleteCatalog();
  }

  /// Finds the books that are new, or were looked up long ago. Does nothing without an
  /// account. While this runs already, it starts again after that.
  Future<void> lookUp() async {
    if (!await _connection.isConnected) return;
    if (_running != null) {
      _isAskedAgain = true;
      return;
    }
    _isAskedAgain = false;
    final cancelToken = _running = CancelToken();
    try {
      final books = _outdated();
      if (books.isNotEmpty) {
        _emitCount(isRunning: true);
        await _lookUp(books, cancelToken);
      }
    } on HardcoverException catch (error, stack) {
      switch (error) {
        // The rest is looked up after the next update of the library.
        case HardcoverCancelledException() ||
            HardcoverNetworkException() ||
            HardcoverRateLimitException() ||
            HardcoverUnauthorizedException():
          log('CATALOG_STOPPED ${error.runtimeType}');
        default:
          report(error, stack);
      }
    } catch (error, stack) {
      report(error, stack);
    }
    if (_running != cancelToken) return;
    _running = null;
    _emitCount(isRunning: false);
    if (_isAskedAgain) await lookUp();
  }

  List<StoredBook> _outdated() {
    final matches = _database.readMatches();
    return [
      for (final book in _database.readBooks())
        if (matches[book.isbn] case final match
            when match == null || _isOld(match.checkedAt))
          book,
    ];
  }

  /// Also if the clock was changed.
  static bool _isOld(DateTime time) =>
      clock.now().difference(time).abs() > _fresh;

  Future<void> _lookUp(List<StoredBook> all, CancelToken cancelToken) async {
    final books = await _lookUpChosen(all, cancelToken);
    if (books.isEmpty) return;
    // After a limit, these go on with what wasn't asked before.
    final byIsbn = <String, HardcoverBook?>{};
    await _connection.ask(
      (client) => client.booksByIsbn(
        [
          for (final StoredBook(:isbn) in books)
            if (!byIsbn.containsKey(isbn)) isbn,
        ],
        onBatch: byIsbn.addAll,
        cancelToken: cancelToken,
      ),
    );
    final byTitle = <String, List<HardcoverBook>>{};
    await _connection.ask(
      (client) => client.booksByTitle(
        [
          for (final book in books)
            for (final title in titlesOf(book.title))
              if (!byTitle.containsKey(title)) title,
        ],
        onBatch: byTitle.addAll,
        cancelToken: cancelToken,
      ),
    );
    final found = [for (final books in byTitle.values) ...books];
    final matches = {
      for (final book in books)
        book.isbn: ?_match(book, found, byIsbn: byIsbn[book.isbn]),
    };
    _save(matches, cancelToken);
    _emitCount(isRunning: true);

    // These have another title there, such as one with a subtitle.
    for (final book in books) {
      if (matches.containsKey(book.isbn)) continue;
      await Future<void>.delayed(_pause);
      if (cancelToken.isCancelled) return;
      final found = await _connection.ask(
        (client) => client.searchBooks(
          [book.title, ?book.authors.firstOrNull].join(' '),
          cancelToken: cancelToken,
        ),
      );
      _save({book.isbn: _match(book, found)}, cancelToken);
    }
  }

  /// Finds out more about the books that the listener chose. Returns the others.
  Future<List<StoredBook>> _lookUpChosen(
    List<StoredBook> books,
    CancelToken cancelToken,
  ) async {
    final choices = _database.readChoices();
    final ids = [for (final book in books) ?choices[book.isbn]];
    final found = ids.isEmpty
        ? const <int, HardcoverBook>{}
        : await _connection.ask(
            (client) => client.booksById(ids, cancelToken: cancelToken),
          );
    final others = <StoredBook>[];
    for (final book in books) {
      final StoredBook(:isbn) = book;
      final id = choices[isbn];
      final chosen = found[id];
      if (!choices.containsKey(isbn)) {
        others.add(book);
      } else if (_database.readChoices()[isbn] != id) {
        // The listener changed it in the meantime, which is looked up after this.
      } else if (id != null && chosen == null) {
        // It was deleted there, so they can't mean that anymore.
        _database.deleteChoice(isbn);
        others.add(book);
      } else {
        // It can have been merged into another.
        if (chosen?.id != id) {
          _database.writeChoice(isbn, chosen?.id, clock.now());
        }
        _save({isbn: chosen}, cancelToken);
      }
    }
    return others;
  }

  /// Finds what the book could be, for the listener to choose.
  Future<void> search(String isbn, String text) async {
    _searchToken.cancel();
    final cancelToken = _searchToken = CancelToken();
    final match = _database.readMatches()[isbn];
    final current = match?.bookId;
    HardcoverBook? now;
    var books = const <HardcoverBook>[];
    final problem = await _try(() async {
      if (!await _connection.isConnected) {
        throw const HardcoverCancelledException();
      }
      final found = await _connection.ask(
        (client) =>
            client.searchBooks(text, limit: 20, cancelToken: cancelToken),
      );
      now =
          found.where((book) => book.id == current).firstOrNull ??
          (current == null
              ? null
              : (await _connection.ask(
                  (client) =>
                      client.booksById([current], cancelToken: cancelToken),
                ))[current]);
      books = [
        ?now,
        for (final book in found)
          if (book.id != now?.id) book,
      ];
    });
    // Only the latest is still on the screen.
    if (_searchToken != cancelToken) return;
    _found = {for (final book in books) book.id: book};
    _emit(
      CatalogSearched(
        isbn,
        text,
        problem != null
            ? Failure(problem)
            : Success(
                MatchChoices(
                  [...books.map(_view)],
                  // It can have been merged into another.
                  current: now?.id,
                  isChosen: match?.isChosen ?? false,
                ),
              ),
      ),
    );
  }

  static CatalogBook _view(HardcoverBook book) => CatalogBook(
    id: book.id,
    title: book.title.isEmpty ? 'Untitled' : book.title,
    authors: book.authors.map((author) => author.name).join(', '),
    about: [
      if (book.releaseYear ?? book.releaseDate?.year case final year?) '$year',
      if (book.series.where((s) => !s.isCompilation).firstOrNull
          case final place?)
        inSeries(place.name, place.position),
      '${book.readerCount} reader${book.readerCount == 1 ? '' : 's'}',
    ].join(', '),
    coverUrl: (book.audioCoverUrl ?? book.coverUrl)?.toString(),
    page: '${book.page}',
  );

  /// The listener knows which book it is, or that it is none if [bookId] is null. This
  /// also works without a network.
  void choose(String isbn, int? bookId) {
    _database.writeChoice(isbn, bookId, clock.now());
    if (_found[bookId] case final book?) {
      _database.writeMatches({isbn: book}, clock.now());
    }
    _emitCount(isRunning: _running != null);
    unawaited(lookUp());
  }

  /// Forgets what the listener chose.
  void forget(String isbn) {
    _database.deleteChoice(isbn);
    _emitCount(isRunning: _running != null);
    unawaited(lookUp());
  }

  /// Finds the page on Libro.fm of a book that the listener doesn't have.
  Future<void> findInStore(int bookId) async {
    try {
      _emit(StoreSearched(bookId, await _store.find(bookId)));
    } on LibroFmNetworkException catch (error) {
      _emit(CommandFailed(FindInStore(bookId), describe(error)));
    }
  }

  /// Calls [show] with all books of the series [name], or without if they aren't known.
  /// Does that again when Hardcover says more.
  ///
  /// [readGroup] finds the books of it that are in the library.
  Future<void> openSeries(
    String name, {
    required List<StoredBook> Function() readGroup,
    required ShowWhole show,
  }) {
    final key = groupKey(GroupKind.series, name);
    final id =
        findSeries(name, readGroup(), _database.readPlaces()) ??
        // None of its books is in the library, or none was found.
        _database
            .readSeriesNames()
            .where((other) => groupKey(GroupKind.series, other.name) == key)
            .firstOrNull
            ?.id;
    if (id == null) return _openUnknown(show);
    return _open(
      ('series', id),
      readTime: () => _database.readSeries(id)?.checkedAt,
      showSaved: () {
        final series = _database.readSeries(id)?.series;
        if (series == null) return false;
        show(
          Success((name: series.name, page: '${series.page}')),
          seriesSections(
            id,
            series,
            group: readGroup(),
            library: _database.readBooks(),
            matches: _database.readMatches(),
            places: _database.readPlaces(),
            now: clock.now(),
            wishes: findWishes(_database.readWishlist(), [
              for (final entry in series.books) entry.book,
            ]),
          ),
        );
        return true;
      },
      ask: (cancelToken) async {
        final series = await _connection.ask(
          (client) => client.series(id, cancelToken: cancelToken),
        );
        return () => _database.writeSeries(id, series, clock.now());
      },
      show: show,
    );
  }

  /// The same for the author [name].
  Future<void> openAuthor(
    String name, {
    required List<StoredBook> Function() readGroup,
    required ShowWhole show,
  }) {
    final author = findAuthor(
      name,
      readGroup(),
      _database.readCatalogAuthors(),
    );
    if (author == null) return _openUnknown(show);
    return _open(
      ('author', author.id),
      readTime: () => _database.readAuthor(author.id)?.checkedAt,
      showSaved: () {
        final found = _database.readAuthor(author.id)?.found;
        if (found == null) return false;
        show(
          Success((name: found.author.name, page: '${found.author.page}')),
          authorSections(
            found.books,
            group: readGroup(),
            library: _database.readBooks(),
            matches: _database.readMatches(),
            places: _database.readPlaces(),
            collections: _database.readOwnCollections(),
            now: clock.now(),
            wishes: findWishes(_database.readWishlist(), found.books),
          ),
        );
        return true;
      },
      ask: (cancelToken) async {
        final found = await _connection.ask(
          (client) => client.authorBooks(
            author.id,
            limit: _maxAuthorBooks,
            cancelToken: cancelToken,
          ),
        );
        return () => _database.writeAuthor(author, found?.books, clock.now());
      },
      show: show,
    );
  }

  /// The books can still be found. Then the UI asks again.
  Future<void> _openUnknown(ShowWhole show) async =>
      show(_running == null ? const Initial() : const Pending());

  /// Shows what is saved, and asks Hardcover if that is old or missing. [showSaved]
  /// returns false if there is nothing to show. [ask] returns what saves the answer.
  Future<void> _open(
    Object key, {
    required DateTime? Function() readTime,
    required bool Function() showSaved,
    required Future<void Function()> Function(CancelToken) ask,
    required ShowWhole show,
  }) async {
    final isShown = showSaved();
    final time = readTime();
    if (time != null && !_isOld(time) || !await _connection.isConnected) {
      if (!isShown) show(const Initial());
      return;
    }
    if (!isShown) show(const Pending());
    final cancelToken = _openToken;
    final asking = _asking[key] ??= _try(() async {
      final save = await ask(cancelToken);
      // It was disconnected, and the rest is deleted already.
      if (cancelToken.isCancelled) throw const HardcoverCancelledException();
      save();
    });
    final problem = await asking;
    if (_asking[key] == asking) _asking.remove(key)?.ignore();
    if (problem == null && showSaved() || isShown) return;
    show(switch (problem) {
      // It doesn't exist there, or there is no account anymore.
      null || LoadProblem.signedOut => const Initial(),
      _ => Failure(problem),
    });
  }

  /// Why something that a page waits for didn't work, or null if it did.
  static Future<LoadProblem?> _try(Future<void> Function() ask) async {
    try {
      await ask();
      return null;
    } on HardcoverException catch (error, stack) {
      switch (error) {
        case HardcoverCancelledException() || HardcoverUnauthorizedException():
          return LoadProblem.signedOut;
        case HardcoverNetworkException():
          return LoadProblem.unreachable;
        case HardcoverRateLimitException():
          log('CATALOG_STOPPED ${error.runtimeType}');
        default:
          report(error, stack);
      }
    } catch (error, stack) {
      report(error, stack);
    }
    return LoadProblem.failed;
  }

  static HardcoverBook? _match(
    StoredBook book,
    Iterable<HardcoverBook> candidates, {
    HardcoverBook? byIsbn,
  }) => matchBook(
    title: book.title,
    subtitle: book.subtitle,
    authors: book.authors,
    byIsbn: byIsbn,
    candidates: candidates,
  );

  void _save(Map<String, HardcoverBook?> matches, CancelToken cancelToken) {
    // It was disconnected, and the rest is deleted already.
    if (cancelToken.isCancelled) throw const HardcoverCancelledException();
    _database.writeMatches(matches, clock.now());
  }

  void _emitCount({required bool isRunning}) {
    final matches = _database.readMatches();
    final books = _database.readBooks();
    final missing = [
      for (final book in books)
        if (matches[book.isbn]?.bookId == null) book.isbn,
    ];
    _emit(
      CatalogCounted(
        found: books.length - missing.length,
        total: books.length,
        missing: missing,
        isRunning: isRunning,
      ),
    );
  }
}
