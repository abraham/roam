import 'dart:async';

import 'package:collection/collection.dart';
import 'package:dio/dio.dart';

import 'api.dart';
import 'auth.dart';
import 'author_books.dart';
import 'book.dart';
import 'config.dart';
import 'exceptions.dart';
import 'isbn.dart';
import 'json.dart';
import 'queries.dart' as queries;
import 'series.dart';
import 'session.dart';

/// Finds books in the catalog of Hardcover, and reads series and the books of authors.
/// Changes nothing, and reads nothing about the account.
///
/// An account can make 60 requests per minute. For free, that is up to 10 at once and
/// 5,000 per day, and supporters of Hardcover can make 15 and 50,000. Each method says how
/// many it makes. Beyond the limit, they throw a [HardcoverRateLimitException].
///
/// Add no interceptor to [Dio] that logs requests: they contain the token.
///
/// Requests stop with a [HardcoverCancelledException] when their [CancelToken] is
/// cancelled.
class HardcoverClient {
  /// Uses an access token that nobody replaces, such as an API key for a script of your
  /// own. It works with and without `Bearer` at its start.
  HardcoverClient(
    Dio dio, {
    required String accessToken,
    required HardcoverConfig config,
  }) : _api = Api(dio, config),
       _session = FixedSession(
         accessToken.trim().replaceFirst(
           RegExp(r'^Bearer\s+', caseSensitive: false),
           '',
         ),
       );

  /// Uses an account that was connected with [auth], and replaces its access token when
  /// that ends or doesn't work anymore.
  ///
  /// [onTokens] gets the new tokens, and has to save them before anything else: the ones
  /// before don't work anymore. Requests wait for it, and fail if it does.
  ///
  /// Never have two of these for an account at the same time, also not in another isolate.
  /// Hardcover disconnects it if both replace the same tokens. After disconnecting it
  /// yourself, [onTokens] can still be called for a request that was running.
  ///
  /// Requests throw a [HardcoverUnauthorizedException] once the account has to be connected
  /// again.
  HardcoverClient.connected(
    Dio dio, {
    required HardcoverAuth auth,
    required HardcoverTokens tokens,
    required FutureOr<void> Function(HardcoverTokens tokens) onTokens,
    required HardcoverConfig config,
  }) : _api = Api(dio, config),
       _session = ConnectedSession(auth, tokens, onTokens);

  /// So a query doesn't get too slow for Hardcover.
  static const _isbnsAtOnce = 100;
  static const _idsAtOnce = 100;

  /// There are several books with most titles, and this takes about 3 seconds.
  static const _titlesAtOnce = 50;

  /// Hardcover returns no more, and doesn't say if there are.
  static const _authorBooksAtOnce = 100;

  final Api _api;
  final Session _session;

  Future<Json> _query(
    String query,
    Json variables, [
    CancelToken? cancelToken,
  ]) async {
    Future<Json> ask(String accessToken) => _api.query(
      query,
      variables,
      accessToken: accessToken,
      cancelToken: cancelToken,
    );

    final token = await _session.current();
    try {
      return await ask(token);
    } on HardcoverUnauthorizedException {
      final next = await _session.replace(token);
      if (next == token) rethrow;
      return ask(next);
    }
  }

  /// The books with these ISBNs, by ISBN as it was given, without those that Hardcover
  /// doesn't know. They can have 10 or 13 digits, with or without hyphens.
  ///
  /// One request for every 100 ISBNs. [onBatch] gets the answer of each, with null for what
  /// Hardcover doesn't know, so nothing is lost if a later one fails.
  Future<Map<String, HardcoverBook>> booksByIsbn(
    Iterable<String> isbns, {
    FutureOr<void> Function(Map<String, HardcoverBook?> batch)? onBatch,
    CancelToken? cancelToken,
  }) async {
    final given = <String, List<String>>{};
    for (final isbn in isbns.toSet()) {
      (given[toIsbn13(isbn)] ??= []).add(isbn);
    }
    final books = <String, HardcoverBook>{};
    for (final batch in given.keys.slices(_isbnsAtOnce)) {
      final data = await _query(queries.booksByIsbn, {
        'isbns': batch,
      }, cancelToken);
      final found = <String, HardcoverBook>{};
      for (final edition in data.objects('editions')) {
        final book = edition.optionalObject('book');
        if (book == null) continue;
        // The first one is the most popular.
        found.putIfAbsent(
          edition.string('isbn_13'),
          // It can have been merged into another.
          () => parseBook(book.optionalObject('canonical') ?? book),
        );
      }
      final answer = {
        for (final isbn in batch)
          for (final name in given[isbn]!) name: found[isbn],
      };
      for (final MapEntry(:key, :value) in answer.entries) {
        if (value != null) books[key] = value;
      }
      await onBatch?.call(answer);
    }
    return books;
  }

  /// The books with these IDs, by ID, without those that don't exist anymore. One that was
  /// merged into another is that one now, which has an ID of its own.
  ///
  /// One request for every 100 IDs. [onBatch] gets the answer of each, with null for what
  /// doesn't exist, so nothing is lost if a later one fails.
  Future<Map<int, HardcoverBook>> booksById(
    Iterable<int> ids, {
    FutureOr<void> Function(Map<int, HardcoverBook?> batch)? onBatch,
    CancelToken? cancelToken,
  }) async {
    final books = <int, HardcoverBook>{};
    for (final batch in ids.toSet().slices(_idsAtOnce)) {
      final data = await _query(queries.booksNow, {'ids': batch}, cancelToken);
      for (final book in data.objects('books')) {
        books[book.integer('id')] = parseBook(
          book.optionalObject('canonical') ?? book,
        );
      }
      await onBatch?.call({for (final id in batch) id: books[id]});
    }
    return books;
  }

  /// All books with exactly one of these titles, with the most popular first. Many
  /// different books have the same one, so compare the authors.
  ///
  /// One request for every 50 titles, which finds up to 1,000 books and leaves out the
  /// least popular others. [onBatch] gets the answer of each, by title, so nothing is lost
  /// if a later one fails.
  Future<List<HardcoverBook>> booksByTitle(
    Iterable<String> titles, {
    FutureOr<void> Function(Map<String, List<HardcoverBook>> batch)? onBatch,
    CancelToken? cancelToken,
  }) async {
    final books = <HardcoverBook>[];
    for (final batch in titles.toSet().slices(_titlesAtOnce)) {
      final data = await _query(queries.booksByTitle, {
        'titles': batch,
      }, cancelToken);
      final found = [...data.objects('books').map(parseBook)];
      books.addAll(found);
      await onBatch?.call({
        for (final title in batch)
          title: [
            for (final book in found)
              if (book.title == title) book,
          ],
      });
    }
    // Each answer has an order of its own.
    return books..sort((a, b) {
      final readers = b.readerCount.compareTo(a.readerCount);
      return readers != 0 ? readers : a.id.compareTo(b.id);
    });
  }

  /// Books that match [text], such as a title and an author, in Hardcover's order.
  ///
  /// The first one is often not the right one, but a summary or a study guide. Compare
  /// the title and the authors, and then prefer the one with the most readers.
  ///
  /// Two requests, or one if nothing matches.
  Future<List<HardcoverBook>> searchBooks(
    String text, {
    int limit = 10,
    CancelToken? cancelToken,
  }) async {
    final data = await _query(queries.search, {
      'text': text,
      'limit': limit,
    }, cancelToken);
    final result = data.optionalObject('search');
    if (result?.optionalString('error') case final error?) {
      throw HardcoverQueryException(error);
    }
    final ids = switch (result?['ids']) {
      final List<Object?> ids => ids.whereType<int>().toList(),
      _ => throw const HardcoverFormatException('"ids" is invalid'),
    };
    if (ids.isEmpty) return const [];
    final found = await _query(queries.booksById, {'ids': ids}, cancelToken);
    final books = {
      for (final book in found.objects('books').map(parseBook)) book.id: book,
    };
    return [for (final id in ids) ?books[id]];
  }

  /// A series with all of its books, or null if there is none with this ID.
  ///
  /// One request, or two if it was merged into another. The result has the ID of that
  /// one then.
  Future<HardcoverSeries?> series(int id, {CancelToken? cancelToken}) async {
    Future<Json?> ask(int id) async => (await _query(queries.series, {
      'id': id,
    }, cancelToken)).optionalObject('series_by_pk');

    var json = await ask(id);
    if (json?.optionalInt('canonical_id') case final other?) {
      json = await ask(other);
    }
    if (json == null) return null;
    final author = json.optionalObject('author');
    final labels = <String>{};
    return HardcoverSeries(
      id: json.integer('id'),
      name: json.optionalString('name') ?? '',
      author: author == null ? null : parseAuthor(author),
      isCompleted: switch (json['is_completed']) {
        final bool value => value,
        _ => null,
      },
      mainBookCount: json.optionalInt('primary_books_count'),
      books: List.unmodifiable([
        ..._entries(json, 'numbered'),
        ..._entries(json, 'others'),
      ]),
      compilations: List.unmodifiable([
        for (final entry in _entries(json, 'compilations'))
          // The first one with the same books is the most popular. Without a label,
          // nothing says which books it has.
          if (entry.label == null || labels.add(entry.label!)) entry,
      ]),
    );
  }

  static Iterable<SeriesEntry> _entries(Json json, String key) =>
      json.objects(key).map(parseSeriesEntry).nonNulls;

  /// An author and what they wrote, or null if there is no author with
  /// this ID. Famous authors have many hundreds of books, most of them translations and
  /// parts, so [limit] leaves out the least popular ones.
  ///
  /// One request for every 100 books, and one more if the author was merged into
  /// another.
  Future<HardcoverAuthorBooks?> authorBooks(
    int authorId, {
    int? limit,
    CancelToken? cancelToken,
  }) async {
    Future<Json?> ask(int id, int offset) async => (await _query(
      queries.authorBooks,
      {'id': id, 'limit': _authorBooksAtOnce, 'offset': offset},
      cancelToken,
    )).optionalObject('authors_by_pk');

    var id = authorId;
    var json = await ask(id, 0);
    if (json?.optionalInt('canonical_id') case final other?) {
      id = other;
      json = await ask(id, 0);
    }
    final books = <int, HardcoverBook>{};
    for (var offset = 0; json != null;) {
      final contributions = json.objects('contributions');
      for (final contribution in contributions) {
        final book = contribution.optionalObject('book');
        // Someone can be there twice for the same book.
        if (book == null || books.containsKey(book.integer('id'))) continue;
        books[book.integer('id')] = parseBook(book);
      }
      if (contributions.length < _authorBooksAtOnce ||
          limit != null && books.length >= limit) {
        return HardcoverAuthorBooks(
          author: parseAuthor(json),
          books: List.unmodifiable(books.values.take(limit ?? books.length)),
        );
      }
      offset += _authorBooksAtOnce;
      json = await ask(id, offset);
    }
    return null;
  }
}
