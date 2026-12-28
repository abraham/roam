import 'dart:async';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:hardcover/hardcover.dart';
import 'package:roam/engine/accounts/accounts.dart' show TokenStore;
import 'package:roam/engine/catalog/connection.dart';
import 'package:roam/engine/catalog/match.dart';
import 'package:roam/engine/database/database.dart';
import 'package:roam/engine/report.dart';
import 'package:roam/model/messages.dart';

/// What Hardcover knows about the books in the library, if the listener connected an
/// account there.
///
/// Libro.fm decides which books there are. This only finds out which ones of Hardcover
/// those are, and keeps that for when there is no network.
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

  void start() => _connection.start();

  Future<void> connect() => _connection.connect();

  Future<void> finish(String redirect) => _connection.finish(redirect);

  /// Also forgets what came from there.
  Future<void> disconnect() async {
    _running?.cancel();
    _running = null;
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
    final now = clock.now();
    return [
      for (final book in _database.readBooks())
        if (matches[book.isbn] case final match
            when match == null ||
                // Also if the clock was changed.
                now.difference(match.checkedAt).abs() > _fresh)
          book,
    ];
  }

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
