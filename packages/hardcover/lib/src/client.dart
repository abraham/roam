import 'package:dio/dio.dart';

import 'api.dart';
import 'book.dart';
import 'config.dart';
import 'exceptions.dart';
import 'json.dart';
import 'queries.dart' as queries;
import 'series.dart';

/// Finds books, series, and authors in the catalog of Hardcover. Changes nothing, and
/// reads nothing about the account.
///
/// An account can make 60 requests per minute, 10 of them at once, and 5,000 per day.
/// Each method says how many it makes. Beyond the limit, they throw a
/// [HardcoverRateLimitException].
///
/// Add no interceptor to [Dio] that logs requests: they contain the token.
///
/// Requests stop with a [HardcoverCancelledException] when their [CancelToken] is
/// cancelled.
class HardcoverClient {
  HardcoverClient(
    Dio dio, {
    required this._accessToken,
    HardcoverConfig config = const HardcoverConfig(),
  }) : _api = Api(dio, config);

  /// So a query doesn't get too slow for Hardcover.
  static const _isbnsAtOnce = 100;
  static const _idsAtOnce = 100;

  /// There are several books with most titles, and this takes about 3 seconds.
  static const _titlesAtOnce = 50;

  /// Hardcover returns no more, and doesn't say if there are.
  static const _authorBooksAtOnce = 100;

  final Api _api;
  final String _accessToken;

  Future<Json> _query(
    String query,
    Json variables, [
    CancelToken? cancelToken,
  ]) => _api.query(
    query,
    variables,
    accessToken: _accessToken,
    cancelToken: cancelToken,
  );

  /// The books with these ISBN-13s, by ISBN, without those that Hardcover doesn't know.
  ///
  /// One request for every 100 ISBNs.
  Future<Map<String, HardcoverBook>> booksByIsbn(
    Iterable<String> isbns, {
    CancelToken? cancelToken,
  }) async {
    final all = isbns.toSet().toList();
    final books = <String, HardcoverBook>{};
    for (var i = 0; i < all.length; i += _isbnsAtOnce) {
      final data = await _query(queries.booksByIsbn, {
        'isbns': all.skip(i).take(_isbnsAtOnce).toList(),
      }, cancelToken);
      for (final edition in data.objects('editions')) {
        final book = edition.optionalObject('book');
        if (book == null) continue;
        // The first one is the most popular.
        books.putIfAbsent(
          edition.string('isbn_13'),
          // It can have been merged into another.
          () =>
              HardcoverBook.fromJson(book.optionalObject('canonical') ?? book),
        );
      }
    }
    return books;
  }

  /// The books with these IDs, by ID, without those that don't exist anymore. One that was
  /// merged into another is that one now, which has an ID of its own.
  ///
  /// One request for every 100 IDs.
  Future<Map<int, HardcoverBook>> booksById(
    Iterable<int> ids, {
    CancelToken? cancelToken,
  }) async {
    final all = ids.toSet().toList();
    final books = <int, HardcoverBook>{};
    for (var i = 0; i < all.length; i += _idsAtOnce) {
      final data = await _query(queries.booksNow, {
        'ids': all.skip(i).take(_idsAtOnce).toList(),
      }, cancelToken);
      for (final book in data.objects('books')) {
        books[book.integer('id')] = HardcoverBook.fromJson(
          book.optionalObject('canonical') ?? book,
        );
      }
    }
    return books;
  }

  /// All books with exactly one of these titles, with the most popular first. Many
  /// different books have the same one, so compare the authors.
  ///
  /// One request for every 50 titles.
  Future<List<HardcoverBook>> booksByTitle(
    Iterable<String> titles, {
    CancelToken? cancelToken,
  }) async {
    final all = titles.toSet().toList();
    return [
      for (var i = 0; i < all.length; i += _titlesAtOnce)
        ...(await _query(queries.booksByTitle, {
          'titles': all.skip(i).take(_titlesAtOnce).toList(),
        }, cancelToken)).objects('books').map(HardcoverBook.fromJson),
    ];
  }

  /// Books that match [text], such as a title and an author, in Hardcover's order.
  ///
  /// The first one is often not the right one, but a summary or a study guide. Compare
  /// the title and the authors, and then prefer the one with the most readers.
  ///
  /// Two requests, or one if nothing matches.
  Future<List<HardcoverBook>> search(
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
      for (final book in found.objects('books').map(HardcoverBook.fromJson))
        book.id: book,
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
      name: json.string('name'),
      author: author == null ? null : HardcoverAuthor.fromJson(author),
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
      json.objects(key).map(SeriesEntry.fromJson).nonNulls;

  /// What an author wrote, with the most popular first, or null if there is no author with
  /// this ID. Famous authors have many hundreds of books, most of them translations and
  /// parts, so [limit] leaves out the least popular ones.
  ///
  /// One request for every 100 books, and one more if the author was merged into
  /// another.
  Future<List<HardcoverBook>?> authorBooks(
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
        books[book.integer('id')] = HardcoverBook.fromJson(book);
      }
      if (contributions.length < _authorBooksAtOnce ||
          limit != null && books.length >= limit) {
        return [...books.values.take(limit ?? books.length)];
      }
      offset += _authorBooksAtOnce;
      json = await ask(id, offset);
    }
    return null;
  }
}
