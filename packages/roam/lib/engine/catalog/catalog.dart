import 'dart:async';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:hardcover/hardcover.dart';
import 'package:roam/engine/accounts/accounts.dart' show TokenStore;
import 'package:roam/engine/catalog/connection.dart';
import 'package:roam/engine/catalog/match.dart';
import 'package:roam/engine/catalog/series.dart';
import 'package:roam/engine/database/database.dart';
import 'package:roam/engine/report.dart';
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
  }) {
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

  /// Of what is running, if anything.
  CancelToken? _running;

  /// The series that are asked for now, by ID.
  final _asking = <int, Future<LoadProblem?>>{};
  var _seriesToken = CancelToken();

  void start() => _connection.start();

  Future<void> connect() => _connection.connect();

  Future<void> finish(String redirect) => _connection.finish(redirect);

  /// Also forgets what came from there.
  Future<void> disconnect() async {
    _running?.cancel();
    _running = null;
    _seriesToken.cancel();
    _seriesToken = CancelToken();
    _asking.clear();
    await _connection.disconnect();
    _database.deleteCatalog();
  }

  /// Finds the books that are new, or were looked up long ago. Does nothing without an
  /// account, or while this runs already.
  Future<void> lookUp() async {
    if (!await _connection.isConnected || _running != null) return;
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

  Future<void> _lookUp(List<StoredBook> books, CancelToken cancelToken) async {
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

  Future<LoadProblem?> _askForSeries(int id) async {
    final cancelToken = _seriesToken;
    try {
      final series = await _connection.ask(
        (client) => client.series(id, cancelToken: cancelToken),
      );
      // It was disconnected, and the rest is deleted already.
      if (cancelToken.isCancelled) return LoadProblem.signedOut;
      _database.writeSeries(id, series, clock.now());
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
    _emit(
      CatalogCounted(
        found: books.where((b) => matches[b.isbn]?.bookId != null).length,
        total: books.length,
        isRunning: isRunning,
      ),
    );
  }
}
