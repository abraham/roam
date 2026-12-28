import 'dart:async';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:hardcover/hardcover.dart';
import 'package:librofm/librofm.dart' show LibroFmNetworkException;
import 'package:roam/engine/accounts/accounts.dart' show TokenStore;
import 'package:roam/engine/catalog/connection.dart';
import 'package:roam/engine/catalog/match.dart';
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

/// What Hardcover knows about the books in the library, if the listener connected an
/// account there.
///
/// Libro.fm decides which books there are. This finds out which ones of Hardcover those are,
/// and which others are in the same series. It keeps that for when there is no network.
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

  /// The series that are asked for now, by ID.
  final _asking = <int, Future<LoadProblem?>>{};
  var _seriesToken = CancelToken();

  void start() => _connection.start();

  Future<void> connect() => _connection.connect();

  Future<void> finish(String redirect) => _connection.finish(redirect);

  /// Also forgets what came from there, but not what the listener chose.
  Future<void> disconnect() async {
    _running?.cancel();
    _running = null;
    _searchToken.cancel();
    _seriesToken.cancel();
    _seriesToken = CancelToken();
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
    final byIsbn = await _connection.ask(
      (client) => client.booksByIsbn([
        for (final book in books) book.isbn,
      ], cancelToken: cancelToken),
    );
    final byTitle = await _connection.ask(
      (client) => client.booksByTitle([
        for (final book in books) ...titlesOf(book.title),
      ], cancelToken: cancelToken),
    );
    final matches = {
      for (final book in books)
        book.isbn: ?_match(book, byTitle, byIsbn: byIsbn[book.isbn]),
    };
    _save(matches, cancelToken);
    _emitCount(isRunning: true);

    // These have another title there, such as one with a subtitle.
    for (final book in books) {
      if (matches.containsKey(book.isbn)) continue;
      await Future<void>.delayed(_pause);
      if (cancelToken.isCancelled) return;
      final found = await _connection.ask(
        (client) => client.search(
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
        (client) => client.search(text, limit: 20, cancelToken: cancelToken),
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
    required void Function(WholeSeries whole, [List<GroupSection>? sections])
    show,
  }) async {
    final id = findSeries(name, readGroup(), _database.readPlaces());
    if (id == null) {
      // Its books can still be found. Then the UI asks again.
      return show(_running == null ? const Initial() : const Pending());
    }

    /// Returns false if there is nothing to show.
    bool showSaved(StoredSeries? saved) {
      final series = saved?.series;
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
        ),
      );
      return true;
    }

    final saved = _database.readSeries(id);
    final isShown = showSaved(saved);
    if (saved != null && !_isOld(saved.checkedAt) ||
        !await _connection.isConnected) {
      if (!isShown) show(const Initial());
      return;
    }
    if (!isShown) show(const Pending());
    final asking = _asking[id] ??= _askForSeries(id);
    final problem = await asking;
    if (_asking[id] == asking) _asking.remove(id)?.ignore();
    if (problem == null && showSaved(_database.readSeries(id)) || isShown) {
      return;
    }
    show(switch (problem) {
      // It doesn't exist there, or there is no account anymore.
      null || LoadProblem.signedOut => const Initial(),
      _ => Failure(problem),
    });
  }

  Future<LoadProblem?> _askForSeries(int id) {
    final cancelToken = _seriesToken;
    return _try(() async {
      final series = await _connection.ask(
        (client) => client.series(id, cancelToken: cancelToken),
      );
      // It was disconnected, and the rest is deleted already.
      if (cancelToken.isCancelled) throw const HardcoverCancelledException();
      _database.writeSeries(id, series, clock.now());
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
