import 'package:dio/dio.dart';

import 'api.dart';
import 'book.dart';
import 'config.dart';
import 'download_manifest.dart';
import 'exceptions.dart';
import 'json.dart';
import 'listening_position.dart';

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

  /// Every book in the library, one request per page.
  ///
  /// Throws rather than returning part of the library, so a book that is
  /// missing from the result was removed. The exception is a removal while the
  /// pages are read, which can hide another book until the next time.
  Future<List<Book>> library({CancelToken? cancelToken}) async {
    final books = <String, Book>{};
    var totalPages = 1;
    for (var page = 1; page <= totalPages; page++) {
      final json = await _get(
        '/api/v12/library',
        query: {'page': page},
        cancelToken: cancelToken,
      );
      totalPages = json.integer('total_pages');
      for (final book in json.objects('audiobooks').map(Book.fromJson)) {
        // A purchase while reading moves books to the next page.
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

  /// The MP3 files of a book, in zips. The links expire, so ask for them right
  /// before downloading.
  Future<DownloadManifest> downloadManifest(
    String isbn, {
    CancelToken? cancelToken,
  }) async => parseDownloadManifest(
    await _get(
      '/api/v10/download-manifest',
      query: {'isbn': isbn},
      cancelToken: cancelToken,
    ),
  );

  /// The book as a single M4B file, or null if there is none.
  ///
  /// The links expire, like those of [downloadManifest].
  Future<DownloadManifest?> m4bManifest(
    String isbn, {
    CancelToken? cancelToken,
  }) async {
    final json = await _getOrNull(
      '/api/v10/download-manifest',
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

  /// Sends listening positions, and returns the ISBNs that Libro.fm updated.
  ///
  /// Books that changed after [PositionUpdate.changedAt] are left out, and stay
  /// as they are.
  /// It may take around 10 seconds before [library] returns the new positions.
  /// Libro.fm may have saved them even if this is cancelled or fails.
  Future<Set<String>> syncPositions(
    List<PositionUpdate> updates, {
    CancelToken? cancelToken,
  }) async {
    if (updates.isEmpty) return const {};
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
              'hide': update.isHidden,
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
      return {for (final isbn in isbns) '$isbn'};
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
