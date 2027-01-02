import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:image/image.dart' show Image, encodeJpg;

/// Answers like Libro.fm, for tests and for `tool/fake_main.dart`. Also like Hardcover,
/// for connecting an account.
///
/// The audio is a WAV file, since that can be generated from any byte on. Android
/// looks at the content, so it plays despite its name.
final class FakeLibroFm implements HttpClientAdapter {
  FakeLibroFm({
    int bookCount = 3,
    this.trackCount = 3,
    this.trackLength = const Duration(minutes: 5),
    this.bytesPerSecond,
    this.coverSize = 32,
  }) : books = [
         for (var i = 1; i <= bookCount; i++)
           {
             'isbn': 9780000000000 + i,
             'title': i % 5 == 0
                 ? 'Book $i, with a Title That Is Quite a Bit Longer Than Others'
                 : 'Book $i',
             'subtitle': i % 3 == 0 ? 'A Subtitle' : null,
             'authors': ['Author ${i % 7}'],
             'series': i % 4 == 0 ? 'Series ${i % 11}' : '',
             'series_num': i % 8 == 0 ? i % 9 + 1 : null,
             'publisher': 'Publisher ${i % 3}',
             'genres': [
               for (final (id, name) in const [
                 (1, 'Fiction'),
                 (2, 'Mystery & Thriller'),
                 (3, 'Essays'),
               ].indexed.where((g) => i % (g.$1 + 1) == 0).map((g) => g.$2))
                 {'id': id, 'name': name},
             ],
             'publication_date': '20${10 + i % 15}-06-15T00:00:00.000Z',
             'description':
                 '<p>The <b>first</b> paragraph of book $i &amp; more.</p>'
                 '<p>The second one is longer, so there is something to '
                 'scroll through.<br />After a line break, it goes on for a '
                 'while about nothing in particular.</p>',
             'cover_url': '//covers.test/$i.jpg',
             'audiobook_info': {
               'narrators': ['Narrator ${i % 5}'],
               'duration': trackLength.inSeconds * trackCount,
             },
           },
       ];

  static const password = 'password';

  /// Newest first, as Libro.fm sends them.
  final List<Map<String, Object?>> books;
  final int trackCount;
  final Duration trackLength;

  /// How fast files download, or null for as fast as possible.
  final int? bytesPerSecond;

  /// The width and height of covers in pixels.
  final int coverSize;

  var accountId = 1;
  var isReachable = true;
  var hasM4b = true;

  /// The next link is too old by the time it is used.
  var isNextLinkExpired = false;

  /// Closes the connection after this many bytes of the next file.
  int? loseConnectionAfter;

  /// Never answers when asked for the state of one book.
  var isStateSlow = false;

  /// Where the listener is, by ISBN, the way Libro.fm stores it.
  final states = <String, Map<String, Object?>>{};

  /// The bookmarks of Libro.fm's own apps, by ISBN.
  final bookmarks = <String, List<Map<String, Object?>>>{};

  /// The accounts of Hardcover that are connected, by refresh token.
  final connected = <String>{};

  final _spent = <String>{};
  final _catalog = <({String? isbn, Map<String, Object?> json})>[];
  final _merged = <int, int>{};
  final _authors = <String>[];
  final _store = <String, Map<String, Object?>>{};
  var _expired = 0;

  /// What the listener would like to have, as Libro.fm sends it.
  final wishlist = <Map<String, Object?>>[];

  /// Only the wishlist can't be read.
  var isWishlistDown = false;

  /// Refreshing doesn't work, but everything else does.
  var isRefreshDown = false;

  /// Hardcover says once that there were too many requests, and how long to wait.
  Duration? hardcoverWait;

  /// Called with the name of each query that Hardcover answers, before it does.
  void Function(String name)? onCatalogQuery;

  /// Hardcover answers with this instead, such as `invalid_client`.
  String? hardcoverError;

  final requests = <RequestOptions>[];
  final _issued = <String>{};
  final _revoked = <String>{};
  var _links = 0;

  static String isbn(int number) => '${9780000000000 + number}';

  Iterable<RequestOptions> requestsTo(String path) =>
      requests.where((request) => request.uri.path == path);

  void revokeTokens() => _revoked.addAll(_issued);

  void wish(int number, String title, {required String author}) =>
      wishlist.add({
        'isbn': 9780000000000 + number,
        'title': title,
        'authors': [author],
        'cover_url': '//covers.test/$number.jpg',
        'catalog_info': {'bookseller_pick': false},
        'audiobook_info': {
          'narrators': ['Narrator'],
        },
      });

  /// What another device does.
  void listenElsewhere(
    String isbn, {
    required DateTime at,
    int? track,
    double seconds = 0,
    bool finished = false,
    bool hidden = false,
  }) => states[isbn] = {
    'track_index': track,
    'track_seconds': seconds,
    'last_touched_at': _time(at),
    'changed_at': _time(at),
    'finished': finished,
    'hidden': hidden,
  };

  void bookmarkElsewhere(
    String isbn,
    String id, {
    required int track,
    required DateTime at,
    double seconds = 0,
    String note = '',
  }) => (bookmarks[isbn] ??= [])
    ..removeWhere((bookmark) => bookmark['uuid'] == id)
    ..add({
      'uuid': id,
      'track_index': track,
      'track_seconds': seconds,
      'note': note,
      'created_at': _time(at),
      'changed_at': _time(at),
    });

  static String _time(DateTime time) => DateTime.fromMillisecondsSinceEpoch(
    time.millisecondsSinceEpoch,
    isUtc: true,
  ).toIso8601String();

  Map<String, Object?> _state(String isbn) =>
      states[isbn] ?? {'track_index': null, 'finished': false, 'hidden': false};

  bool _has(String isbn) => books.any((book) => '${book['isbn']}' == isbn);

  /// Ignores what is older than what it has, like Libro.fm, and other books.
  Map<String, Object?> _sync(Map<String, Object?> body) {
    final updated = <int>[];
    for (final update
        in (body['audiobooks']! as List).cast<Map<String, Object?>>()) {
      final isbn = '${update['isbn']}';
      if (!_has(isbn)) continue;
      final before = _state(isbn);
      final changedAt = DateTime.parse(update['changed_at']! as String);
      if (before['changed_at'] case final String last
          when DateTime.parse(last).isAfter(changedAt)) {
        continue;
      }
      states[isbn] = {
        for (final key in const [
          'track_index',
          'track_seconds',
          'last_touched_at',
          'changed_at',
        ])
          key: update[key],
        'hidden': update['hide'],
        'finished': switch (update['finished']) {
          null => before['finished'],
          final value => value == 'true',
        },
      };
      updated.add(update['isbn']! as int);
    }
    return {'updated_isbns': updated};
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (!isReachable) throw const SocketException('Fake');
    final path = options.uri.path;
    if (options.uri.host == 'files.test') return _file(options);
    if (options.uri.host == 'covers.test') return _cover(options);
    if (options.uri.host == 'api.hardcover.app') return _hardcover(options);
    switch (path) {
      case '/oauth/token':
        final body = options.data as Map<String, Object?>;
        if (body['password'] != password) {
          return _json(
            {'status': 'unauthorized'},
            status: 401,
            headers: {'www-authenticate': 'Bearer error="invalid_grant"'},
          );
        }
        final token = 'token-${requests.length}';
        _issued.add(token);
        return _json({'access_token': token});
      case '/oauth/revoke':
        _revoked.add(
          (options.data as Map<String, Object?>)['token']! as String,
        );
        return _json({});
    }

    if (path.startsWith(_storePath)) {
      final book = _store[path.substring(_storePath.length)];
      return _json({
        'data': book ?? {'audiobook': null},
      }, status: book == null ? 404 : 200);
    }

    // Also those from before the app was restarted.
    final token = '${options.headers['Authorization']}'.split(' ').last;
    if (!token.startsWith('token-') || _revoked.contains(token)) {
      return _json({'error': 'Not authorized.'}, status: 401);
    }
    const statePath = '/api/v12/users/metadata/by_isbn/';
    if (path.startsWith(statePath)) {
      if (isStateSlow) {
        await cancelFuture;
        throw const SocketException('Cancelled');
      }
      final isbn = path.substring(statePath.length);
      return _has(isbn)
          ? _json({'user_metadata': _state(isbn)})
          : _json({}, status: 404, headers: {'server': 'nginx'});
    }
    return switch (path) {
      '/oauth/token/info' => _json({'resource_owner_id': accountId}),
      '/api/v12/library' => _json({
        'total_pages': 1,
        'audiobooks': [
          for (final book in books)
            {
              ...book,
              'user_metadata': {
                ..._state('${book['isbn']}'),
                'bookmarks': bookmarks['${book['isbn']}'] ?? const <Object>[],
              },
            },
        ],
      }),
      '/api/v12/explore/wishlist' when isWishlistDown => _json({}, status: 500),
      '/api/v12/explore/wishlist' => _json({
        'audiobook_collection': {
          'audiobooks': wishlist,
          'page': 1,
          'total_pages': 1,
        },
      }),
      '/api/v12/library/sync_library' => _json(
        _sync(options.data as Map<String, Object?>),
      ),
      '/api/v12/download-manifest' when hasM4b => _json(_manifest()),
      _ => _json({}, status: 404),
    };
  }

  /// A book that Libro.fm sells.
  void addToStore(
    String isbn,
    String title, {
    required String author,
    bool canBuy = true,
    bool canPreorder = false,
  }) => _store[isbn] = {
    'audiobook': {
      'isbn': int.parse(isbn),
      'title': title,
      'authors': [author],
    },
    'purchase_info': {
      'purchase_available': canBuy,
      'preorder_available': canPreorder,
    },
  };

  /// The ISBNs that the store was asked for.
  List<String> get storeQueries => [
    for (final request in requests)
      if (request.uri.path.startsWith(_storePath))
        request.uri.pathSegments.last,
  ];

  static const _storePath = '/api/v12/explore/audiobook_details/';

  /// A book that Hardcover knows.
  void addToCatalog(
    int id,
    String title, {
    required String author,
    String? isbn,
    List<String> otherIsbns = const [],
    int readers = 1,
    String? released = '2020-06-15',
    String? cover,
    List<(int id, String name, double? position)> series = const [],
  }) => _catalog.add((
    isbn: isbn,
    json: {
      'id': id,
      'title': title,
      'users_count': readers,
      'release_date': released,
      'image': cover == null ? null : {'url': cover},
      'audiobooks': [
        for (final isbn in [?isbn, ...otherIsbns]) {'isbn_13': isbn},
      ],
      'audio_covers': <Object?>[],
      'contributions': [
        {
          'author': {'id': _authorId(author), 'name': author},
        },
      ],
      'book_series': [
        for (final (id, name, position) in series)
          {
            'position': position,
            'compilation': false,
            'series': {'id': id, 'name': name},
          },
      ],
    },
  ));

  int _authorId(String name) {
    if (!_authors.contains(name)) _authors.add(name);
    return _authors.indexOf(name) + 1;
  }

  /// Someone removes a book there, or merges it into the one with the ID [into].
  void removeFromCatalog(int id, {int? into}) {
    _catalog.removeWhere((book) => book.json['id'] == id);
    if (into != null) _merged[id] = into;
  }

  Map<String, Object?>? _now(int id) {
    Map<String, Object?>? find(int? id) =>
        _catalog.where((book) => book.json['id'] == id).firstOrNull?.json;
    final other = find(_merged[id]);
    return other == null ? find(id) : {...other, 'id': id, 'canonical': other};
  }

  /// Makes the access tokens of Hardcover unusable, but not the refresh tokens.
  void expireHardcover() => _expired = requests.length;

  /// What it was asked for, such as `BooksByIsbn`.
  List<String> get catalogQueries => [
    for (final request in requests)
      if (request.uri.path == '/v1/graphql') _nameOf(request),
  ];

  static String _nameOf(RequestOptions options) {
    final query = (options.data as Map<String, Object?>)['query']! as String;
    return RegExp(r'^query (\w+)').firstMatch(query)![1]!;
  }

  ResponseBody _hardcover(RequestOptions options) {
    if (hardcoverError case final error?) {
      return _json({'error': error}, status: 401);
    }
    if (options.uri.path == '/v1/graphql') return _query(options);
    final form = options.data as Map<String, String>;
    if (options.uri.path == '/oauth2/revoke') {
      connected.remove(form['token']);
      return _json({});
    }
    if (form['grant_type'] == 'refresh_token') {
      if (isRefreshDown) return _json({}, status: 503);
      final token = form['refresh_token']!;
      if (_spent.contains(token)) {
        // It could have been stolen.
        connected.clear();
        return _json({'error': 'invalid_grant'}, status: 400);
      }
      connected.remove(token);
      _spent.add(token);
    }
    final token = 'hc_rt_${requests.length}';
    connected.add(token);
    return _json({
      'access_token': 'hc_at_${requests.length}',
      'refresh_token': token,
      'expires_in': 604800,
    });
  }

  ResponseBody _query(RequestOptions options) {
    // Also those from before the app was restarted.
    final token = '${options.headers['Authorization']}'.split('_').last;
    if ((int.tryParse(token) ?? 0) <= _expired) {
      return _json({'error': 'invalid_token'}, status: 401);
    }
    if (hardcoverWait case final wait?) {
      hardcoverWait = null;
      return _json(
        {'error': 'Too Many Requests'},
        status: 429,
        headers: {'retry-after': '${wait.inSeconds}'},
      );
    }
    onCatalogQuery?.call(_nameOf(options));
    final variables =
        (options.data as Map<String, Object?>)['variables']!
            as Map<String, Object?>;
    List<Object?> list(String key) => variables[key]! as List<Object?>;
    return _json({
      'data': switch (_nameOf(options)) {
        'BooksByIsbn' => {
          'editions': [
            for (final (:isbn, :json) in _catalog)
              if (list('isbns').contains(isbn)) {'isbn_13': isbn, 'book': json},
          ],
        },
        'BooksByTitle' => {
          'books': [
            for (final (isbn: _, :json) in _catalog)
              if (list('titles').contains(json['title'])) json,
          ],
        },
        'Search' => {
          'search': {
            'error': null,
            'ids': [
              for (final (isbn: _, :json) in _catalog)
                if ('${variables['text']}'.startsWith(
                  '${json['title']}'.split(':').first,
                ))
                  json['id'],
            ],
          },
        },
        'BooksById' => {
          'books': [
            for (final (isbn: _, :json) in _catalog)
              if (list('ids').contains(json['id'])) json,
          ],
        },
        'BooksNow' => {
          'books': [for (final id in list('ids')) ?_now(id! as int)],
        },
        'AuthorBooks' => {
          'authors_by_pk': {
            'id': variables['id'],
            'name': 'An Author',
            'contributions': [
              for (final book
                  in _booksBy(variables['id']! as int)
                      .skip(variables['offset']! as int)
                      .take(variables['limit']! as int))
                {'book': book},
            ],
          },
        },
        'Series' => {'series_by_pk': _series(variables['id']! as int)},
        final name => throw StateError('No answer for $name'),
      },
    });
  }

  /// The most popular one first.
  List<Map<String, Object?>> _booksBy(int author) => [
    for (final (isbn: _, :json) in _catalog)
      if (json case {'contributions': [{'author': {'id': final int id}}]}
          when id == author)
        json,
  ]..sort((a, b) => (b['users_count']! as int) - (a['users_count']! as int));

  /// Null if no book is in it.
  Map<String, Object?>? _series(int id) {
    final entries = [
      for (final (isbn: _, :json) in _catalog)
        for (final place
            in (json['book_series']! as List<Object?>)
                .cast<Map<String, Object?>>())
          if (place
              case {
                'series': {'id': final int other, 'name': final String name},
                'position': final double? position,
              }
              when other == id)
            (
              name: name,
              json: {
                'position': position,
                'details': position?.toString(),
                'compilation': false,
                'book': json,
              },
            ),
    ];
    if (entries.isEmpty) return null;
    List<Object?> where({required bool isNumbered}) => [
      for (final (name: _, :json) in entries)
        if ((json['position'] != null) == isNumbered) json,
    ];
    return {
      'id': id,
      'name': entries.first.name,
      'numbered': where(isNumbered: true),
      'others': where(isNumbered: false),
      'compilations': <Object?>[],
    };
  }

  Map<String, Object?> _manifest() {
    final folder = isNextLinkExpired ? 'expired' : '${++_links}';
    isNextLinkExpired = false;
    return {
      'parts': [
        {
          'url': 'https://files.test/$folder/Book.m4b',
          'size_bytes': _Audio(trackLength * trackCount).length,
        },
      ],
      'tracks': [
        for (var i = 1; i <= trackCount; i++)
          {
            'number': i,
            'length_msec': trackLength.inMilliseconds,
            // Not every track has one.
            'chapter_title': i == 1 ? 'Opening Credits' : null,
          },
      ],
    };
  }

  static ResponseBody _json(
    Object json, {
    int status = 200,
    Map<String, String> headers = const {},
  }) => ResponseBody.fromString(
    jsonEncode(json),
    status,
    headers: {
      for (final MapEntry(:key, :value) in headers.entries) key: [value],
    },
  );

  static final _covers = <(int, int), Uint8List>{};

  /// One of 12 gradients, since making a large one takes a while.
  ResponseBody _cover(RequestOptions options) {
    final number =
        int.parse(options.uri.pathSegments.last.split('.').first) % 12;
    final height = options.uri.pathSegments.first == 'paperback'
        ? coverSize * 3 ~/ 2
        : coverSize;
    final bytes = _covers.putIfAbsent((number, height), () {
      final image = Image(width: coverSize, height: height);
      for (final pixel in image) {
        final (x, y) = (pixel.x / coverSize, pixel.y / height);
        double part(int shift) =>
            128 + 100 * sin(number * 1.3 + shift * 2.1 + x * 2 - y * 3);
        pixel.setRgb(part(0), part(1), part(2));
      }
      return encodeJpg(image, quality: 85);
    });
    return ResponseBody.fromBytes(bytes, 200);
  }

  ResponseBody _file(RequestOptions options) {
    if (options.uri.path.startsWith('/expired/')) {
      return _json({}, status: 403);
    }
    const etag = '"fake"';
    final audio = _Audio(trackLength * trackCount);
    final range = options.headers['range'] ?? options.headers['Range'];
    final from = range == null
        ? 0
        : int.parse(RegExp(r'^bytes=(\d+)-$').firstMatch('$range')![1]!);
    return ResponseBody(
      _send(audio, from),
      from == 0 ? 200 : 206,
      headers: {
        'etag': [etag],
        'content-length': ['${audio.length - from}'],
        if (from > 0)
          'content-range': ['bytes $from-${audio.length - 1}/${audio.length}'],
      },
    );
  }

  Stream<Uint8List> _send(_Audio audio, int from) async* {
    const size = 1 << 16;
    final end = switch (loseConnectionAfter) {
      final bytes? => min(from + bytes, audio.length),
      null => audio.length,
    };
    loseConnectionAfter = null;
    for (var start = from; start < end; start += size) {
      // Also without a speed, since a network never sends everything at once.
      await Future<void>.delayed(
        bytesPerSecond == null
            ? Duration.zero
            : const Duration(seconds: 1) * (size / bytesPerSecond!),
      );
      yield audio.read(start, min(start + size, end));
    }
  }

  /// All bytes of a book's file.
  Uint8List get audio {
    final audio = _Audio(trackLength * trackCount);
    return audio.read(0, audio.length);
  }

  @override
  void close({bool force = false}) {}
}

/// Mono with 8 bits and 8 kHz: a quiet tone at the start of each second.
final class _Audio {
  _Audio(Duration duration)
    : length = _headerLength + duration.inSeconds * _rate;

  static const _headerLength = 44;
  static const _rate = 8000;

  static final _second = Uint8List.fromList([
    for (var i = 0; i < _rate; i++)
      i < _rate ~/ 8 ? 128 + (24 * sin(2 * pi * 440 * i / _rate)).round() : 128,
  ]);

  final int length;

  late final _header = () {
    final data = ByteData(_headerLength);
    void text(int offset, String value) =>
        data.buffer.asUint8List().setAll(offset, ascii.encode(value));
    text(0, 'RIFF');
    data.setUint32(4, length - 8, Endian.little);
    text(8, 'WAVEfmt ');
    data
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, 1, Endian.little)
      ..setUint32(24, _rate, Endian.little)
      ..setUint32(28, _rate, Endian.little)
      ..setUint16(32, 1, Endian.little)
      ..setUint16(34, 8, Endian.little);
    text(36, 'data');
    data.setUint32(40, length - _headerLength, Endian.little);
    return data.buffer.asUint8List();
  }();

  Uint8List read(int start, int end) => Uint8List.fromList([
    for (var i = start; i < end; i++)
      i < _headerLength ? _header[i] : _second[(i - _headerLength) % _rate],
  ]);
}
