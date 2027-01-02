import 'package:dio/dio.dart';

import 'api.dart';
import 'book.dart';
import 'book_update.dart';
import 'config.dart';
import 'download_manifest.dart';
import 'exceptions.dart';
import 'json.dart';
import 'store.dart';
import 'update_result.dart';

/// Reads the library of a signed-in listener and syncs their progress.
///
/// Add no interceptor to [Dio] that logs requests: they contain the token.
///
/// Requests stop with a [LibroFmCancelledException] when their [CancelToken] is
/// cancelled.
class LibroFmClient {
  LibroFmClient(
    Dio dio, {
    required this._accessToken,
    required LibroFmConfig config,
  }) : _api = Api(dio, config);

  final Api _api;
  final String _accessToken;

  Future<Json> _get(
    String path, {
    Map<String, Object?>? query,
    CancelToken? cancelToken,
  }) => _api.send(
    'GET',
    path,
    query: query,
    accessToken: _accessToken,
    cancelToken: cancelToken,
  );

  /// Null when Libro.fm answers with 404.
  Future<Json?> _getOrNull(
    String path, {
    Map<String, Object?>? query,
    CancelToken? cancelToken,
  }) async {
    try {
      return await _get(path, query: query, cancelToken: cancelToken);
    } on LibroFmServerException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  /// The ID of the account that the access token belongs to.
  Future<String> accountId({CancelToken? cancelToken}) async => (await _get(
    '/oauth/token/info',
    cancelToken: cancelToken,
  )).id('resource_owner_id');

  /// Makes the access token unusable, here and everywhere else. Succeeds if it already was.
  ///
  /// Everything else throws a [LibroFmUnauthorizedException] from then on.
  Future<void> signOut({CancelToken? cancelToken}) =>
      _api.revoke(_accessToken, cancelToken: cancelToken);

  /// Every book in the library, one request per page.
  ///
  /// Throws rather than returning part of the library, so a book that is
  /// missing from the result was removed. The exception is a removal while the
  /// pages are read, which can hide another book until the next time.
  Future<List<Book>> library({CancelToken? cancelToken}) =>
      _books('/api/v12/library', (json) => json, cancelToken);

  /// The books on the listener's wishlist, one request per page, in Libro.fm's order.
  ///
  /// They have no [Book.state], and most of the rest isn't known either.
  /// [LibroFmStore.book] says more about one.
  Future<List<Book>> wishlist({CancelToken? cancelToken}) => _books(
    '/api/v12/explore/wishlist',
    (json) => json.object('audiobook_collection'),
    cancelToken,
  );

  /// Every page of a list of books. [read] finds the list in an answer.
  Future<List<Book>> _books(
    String path,
    Json Function(Json json) read,
    CancelToken? cancelToken,
  ) async {
    final books = <String, Book>{};
    var totalPages = 1;
    for (var page = 1; page <= totalPages; page++) {
      final json = read(
        await _get(path, query: {'page': page}, cancelToken: cancelToken),
      );
      totalPages = json.integer('total_pages');
      for (final book in json.objects('audiobooks').map(Book.fromJson)) {
        // A change while reading moves books to the next page.
        books[book.isbn] = book;
      }
    }
    return [...books.values];
  }

  /// The listener's state of one book, or null if it isn't in the library.
  ///
  /// The same as [Book.state], without reading the whole library.
  Future<BookState?> bookState(String isbn, {CancelToken? cancelToken}) async {
    final json = await _getOrNull(
      '/api/v12/users/metadata/by_isbn/${Uri.encodeComponent(isbn)}',
      cancelToken: cancelToken,
    );
    return json == null
        ? null
        : BookState.fromJson(json.object('user_metadata'));
  }

  /// The MP3 files of a book, in zips, or null if Libro.fm doesn't find any, such as for
  /// a book that isn't in the library.
  ///
  /// The links expire, so ask for them right before downloading.
  Future<DownloadManifest?> mp3Manifest(
    String isbn, {
    CancelToken? cancelToken,
  }) async {
    final json = await _getOrNull(
      '/api/v12/download-manifest',
      query: {'isbn': isbn},
      cancelToken: cancelToken,
    );
    return json == null ? null : parseDownloadManifest(json);
  }

  /// The book as a single M4B file, or null if Libro.fm doesn't find one.
  ///
  /// That doesn't say whether the book is in the library. If it matters, [bookState] does.
  /// Books in the library can still have MP3 files, from [mp3Manifest].
  ///
  /// The links expire, like those of [mp3Manifest].
  Future<DownloadManifest?> m4bManifest(
    String isbn, {
    CancelToken? cancelToken,
  }) async {
    final json = await _getOrNull(
      '/api/v12/download-manifest',
      query: {'isbn': isbn, 'format': 'm4b'},
      cancelToken: cancelToken,
    );
    if (json == null) return null;
    final manifest = parseDownloadManifest(json);
    // How Libro.fm answers without an M4B isn't known, so never take the zips
    // for one.
    final isM4b =
        manifest.parts.length == 1 &&
        manifest.parts.single.url.path.toLowerCase().endsWith('.m4b');
    return isM4b ? manifest : null;
  }

  /// Saves where the listener is in books, and whether those are finished or
  /// archived. Libro.fm ignores updates of books that changed after
  /// [BookUpdate.changedAt].
  ///
  /// It may take around 10 seconds before [library] returns the new positions.
  /// Libro.fm may have saved them even if this is cancelled or fails.
  ///
  /// Throws an [ArgumentError], and sends nothing, if a position is negative.
  Future<UpdateResult> updateBooks(
    List<BookUpdate> updates, {
    CancelToken? cancelToken,
  }) async {
    for (final BookUpdate(:position) in updates) {
      if (position.trackIndex < 0 || position.offset.isNegative) {
        throw ArgumentError.value(
          position,
          'updates',
          'has a negative position',
        );
      }
    }
    if (updates.isEmpty) return const UpdateResult(updated: {}, ignored: {});
    final json = await _api.send(
      'POST',
      '/api/v12/library/sync_library',
      accessToken: _accessToken,
      cancelToken: cancelToken,
      body: {
        'audiobooks': [
          for (final update in updates)
            {
              'isbn': _isbn(update.isbn),
              'hide': update.isArchived,
              // Has to be a string: Libro.fm takes the boolean true for false.
              'finished': update.isFinished?.toString(),
              'track_index': update.position.trackIndex,
              'track_seconds': update.position.offset.inMilliseconds / 1000,
              'last_touched_at': _timestamp(update.listenedAt),
              'changed_at': _timestamp(update.changedAt),
            },
        ],
      },
    );
    if (json['updated_isbns'] case final List<Object?> isbns) {
      final updated = {for (final isbn in isbns) '$isbn'};
      return UpdateResult(
        updated: updated,
        ignored: {
          for (final update in updates) update.isbn,
        }.difference(updated),
      );
    }
    throw const LibroFmFormatException('"updated_isbns" is invalid');
  }

  /// A number, as in the library, unless that would be another ISBN, such as without
  /// a zero at the start.
  static Object _isbn(String isbn) {
    final number = int.tryParse(isbn);
    return number != null && '$number' == isbn ? number : isbn;
  }

  /// Libro.fm's format has exactly three decimals, and Dart's may have six.
  static String _timestamp(DateTime time) =>
      DateTime.fromMillisecondsSinceEpoch(
        time.millisecondsSinceEpoch,
        isUtc: true,
      ).toIso8601String();
}
