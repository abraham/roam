import 'dart:io';

import 'package:hardcover/hardcover.dart';
import 'package:test/test.dart';

import 'fake_hardcover.dart';

void main() {
  late FakeHardcover hardcover;
  late HardcoverClient client;

  setUp(() {
    hardcover = FakeHardcover();
    client = HardcoverClient(
      hardcover.dio,
      accessToken: 'hc_at_secret',
      config: config,
    );
  });

  Map<String, Object?> book(int id, {String? title}) => {
    'id': id,
    'title': title ?? 'Book $id',
    'audiobooks': <Object?>[],
    'audio_covers': <Object?>[],
    'contributions': <Object?>[],
    'book_series': <Object?>[],
  };

  group('books by ISBN', () {
    test('has everything about a book', () async {
      hardcover.data({
        'editions': [
          {
            'isbn_13': '9780000000001',
            'book': {
              'id': 7,
              'title': 'A Book',
              'subtitle': 'A Subtitle',
              'book_category_id': 2,
              'compilation': false,
              'release_date': '2031-01-31',
              'release_year': 2031,
              'users_count': 12,
              'image': {'url': 'https://assets.test/7.jpg'},
              'audiobooks': [
                {'isbn_13': '9780000000002'},
                {'isbn_13': '9780000000001'},
                {'isbn_13': '9780000000002'},
              ],
              'audio_covers': [
                for (final (name, width, height) in const [
                  ('tiny', 98, 98),
                  ('paperback', 1000, 1500),
                  ('square', 1000, 990),
                  ('other', 500, 500),
                ])
                  {
                    'image': {
                      'url': 'https://assets.test/$name.jpg',
                      'width': width,
                      'height': height,
                    },
                  },
                {'image': null},
              ],
              'contributions': [
                {
                  'author': {'id': 3, 'name': 'An Author'},
                },
                {'author': null},
              ],
              'book_series': [
                {
                  'position': 1.5,
                  'compilation': false,
                  'series': {'id': 4, 'name': 'A Series'},
                },
                // Hardcover sends whole positions without a point.
                {
                  'position': 2,
                  'compilation': true,
                  'series': {'id': 5, 'name': 'Another'},
                },
                {'position': null, 'compilation': false, 'series': null},
              ],
            },
          },
        ],
      });

      final book = (await client.booksByIsbn([
        '9780000000001',
        '9780000000009',
      ])).values.single;

      expect((book.id, book.title, book.subtitle), (7, 'A Book', 'A Subtitle'));
      expect(book.kind, BookKind.novella);
      expect(book.releaseDate, DateTime.utc(2031, 1, 31));
      expect((book.releaseYear, book.readerCount), (2031, 12));
      expect('${book.coverUrl}', 'https://assets.test/7.jpg');
      expect('${book.audioCoverUrl}', 'https://assets.test/square.jpg');
      expect(book.audioIsbns, ['9780000000002', '9780000000001']);
      expect(
        [for (final author in book.authors) (author.id, author.name)],
        [(3, 'An Author')],
      );
      expect(
        [
          for (final place in book.series)
            (place.seriesId, place.name, place.position, place.isCompilation),
        ],
        [(4, 'A Series', 1.5, false), (5, 'Another', 2.0, true)],
      );
      expect('${book.page}', 'https://hardcover.app/id/book/7');

      final request = hardcover.requests.single;
      expect('${request.uri}', 'https://api.hardcover.app/v1/graphql');
      expect(request.headers['Authorization'], 'Bearer hc_at_secret');
      expect(request.headers['User-Agent'], 'test');
    });

    test('only needs what every book has', () async {
      hardcover.data({
        'editions': [
          {
            'isbn_13': '1',
            'book': {
              ...book(7),
              'title': null,
              'book_category_id': 99,
              'release_date': null,
              'image': {'url': null},
            },
          },
        ],
      });
      final found = (await client.booksByIsbn(['1']))['1']!;
      expect(found.title, isEmpty);
      expect(found.kind, BookKind.other);
      expect((found.releaseDate, found.coverUrl), (null, null));
      expect(found.audioIsbns, isEmpty);
    });

    test('has the other books when something has no name', () async {
      hardcover.data({
        'editions': [
          {
            'isbn_13': '1',
            'book': {
              ...book(7),
              'contributions': [
                {
                  'author': {'id': 3, 'name': ''},
                },
              ],
              'book_series': [
                {
                  'series': {'id': 4, 'name': null},
                },
              ],
            },
          },
          {'isbn_13': '2', 'book': book(8)},
        ],
      });
      final found = await client.booksByIsbn(['1', '2']);
      expect(found.keys, ['1', '2']);
      final HardcoverBook(:authors, :series) = found['1']!;
      expect((authors.single.id, authors.single.name), (3, ''));
      expect((series.single.seriesId, series.single.name), (4, ''));
    });

    test('takes the most popular edition, and follows merged books', () async {
      hardcover.data({
        'editions': [
          {
            'isbn_13': '1',
            'book': {...book(7), 'canonical': book(8)},
          },
          {'isbn_13': '1', 'book': book(9)},
        ],
      });
      expect((await client.booksByIsbn(['1']))['1']?.id, 8);
    });

    test('takes an ISBN in any form, and returns it like that', () async {
      hardcover.data({
        'editions': [
          {'isbn_13': '9780593135204', 'book': book(7)},
          {'isbn_13': '9780804429573', 'book': book(8)},
        ],
      });
      final isbns = [
        '978-0-593-13520-4',
        '0593135202',
        '9780593135204',
        // Its last digit stands for 10.
        '0-8044-2957-X',
        '9780000000000',
      ];
      final books = await client.booksByIsbn(isbns);
      expect(
        {for (final MapEntry(:key, :value) in books.entries) key: value.id},
        {isbns[0]: 7, isbns[1]: 7, isbns[2]: 7, isbns[3]: 8},
      );
      expect(hardcover.variables.single, {
        'isbns': ['9780593135204', '9780804429573', '9780000000000'],
      });
    });

    test('keeps what was found before a limit', () async {
      hardcover
        ..data({
          'editions': [
            {'isbn_13': '5', 'book': book(7)},
          ],
        })
        ..answer({}, status: 429);
      final found = <String, HardcoverBook?>{};
      await expectLater(
        client.booksByIsbn([
          for (var i = 0; i < 150; i++) '$i',
        ], onBatch: found.addAll),
        throwsA(isA<HardcoverRateLimitException>()),
      );
      expect(found, hasLength(100));
      expect((found['5']?.id, found['6']), (7, null));
      expect(found, isNot(contains('100')));
    });

    test('asks for 100 at once, and for each only once', () async {
      hardcover
        ..data({'editions': <Object?>[]})
        ..data({
          'editions': [
            {'isbn_13': '149', 'book': book(7)},
          ],
        });
      final isbns = [for (var i = 0; i < 150; i++) '$i'];
      expect((await client.booksByIsbn([...isbns, ...isbns])).keys, ['149']);
      expect(hardcover.variables, [
        {'isbns': isbns.sublist(0, 100)},
        {'isbns': isbns.sublist(100)},
      ]);
    });

    test('asks nothing about nothing', () async {
      expect(await client.booksByIsbn([]), isEmpty);
      expect(hardcover.requests, isEmpty);
    });
  });

  test('books by title are asked for 50 at once', () async {
    hardcover
      ..data({
        'books': [book(1), book(2)],
      })
      ..data({
        'books': [book(3)],
      });
    final titles = [for (var i = 0; i < 60; i++) 'Title $i'];
    final books = await client.booksByTitle([...titles, ...titles]);
    expect([for (final book in books) book.id], [1, 2, 3]);
    expect(hardcover.variables, [
      {'titles': titles.sublist(0, 50)},
      {'titles': titles.sublist(50)},
    ]);
  });

  test('books by title have the most popular first, also of several '
      'requests', () async {
    Map<String, Object?> read(int id, String title, int readers) => {
      ...book(id, title: title),
      'users_count': readers,
    };
    hardcover
      ..data({
        'books': [read(1, 'Title 0', 5), read(2, 'Title 1', 1)],
      })
      ..data({
        'books': [read(4, 'Title 50', 9), read(3, 'Title 50', 5)],
      });
    final batches = <Map<String, List<HardcoverBook>>>[];
    final books = await client.booksByTitle([
      for (var i = 0; i < 51; i++) 'Title $i',
    ], onBatch: batches.add);
    expect([for (final book in books) book.id], [4, 1, 3, 2]);
    expect([for (final batch in batches) batch.length], [50, 1]);
    expect(batches.first['Title 1']!.single.id, 2);
    expect(batches.first['Title 2'], isEmpty);
    expect([for (final book in batches.last['Title 50']!) book.id], [4, 3]);
  });

  test('books by ID can be another one by now', () async {
    hardcover.data({
      'books': [
        {...book(1), 'canonical': null},
        {...book(2), 'canonical': book(5)},
      ],
    });
    final batches = <Map<int, HardcoverBook?>>[];
    final books = await client.booksById([1, 2, 3, 1], onBatch: batches.add);
    expect(
      {for (final MapEntry(:key, :value) in books.entries) key: value.id},
      {1: 1, 2: 5},
    );
    expect(batches.single.map((id, book) => MapEntry(id, book?.id)), {
      1: 1,
      2: 5,
      3: null,
    });
    expect(hardcover.variables.single, {
      'ids': [1, 2, 3],
    });
  });

  test('says where a book is in its series, for people', () async {
    Map<String, Object?> place(num? position, {String? details}) => {
      'position': position,
      'details': details,
      'compilation': details != null,
      'series': {'id': 4, 'name': 'A Series'},
    };
    hardcover.data({
      'books': [
        {
          ...book(7),
          'book_series': [
            place(1),
            place(1.5),
            place(0),
            place(null),
            place(1, details: '1-3'),
          ],
        },
      ],
    });
    final series = (await client.booksById([7]))[7]!.series;
    expect(
      [for (final SeriesPlace(:label, :isMain) in series) (label, isMain)],
      [
        ('1', true),
        ('1.5', false),
        ('0', false),
        (null, false),
        ('1-3', false),
      ],
    );
  });

  test('books are the same until something about them changes', () async {
    Future<HardcoverBook?> read(Map<String, Object?> change) async {
      hardcover.data({
        'books': [
          {...book(7), ...change},
        ],
      });
      return (await client.booksById([7]))[7];
    }

    final before = await read({});
    final again = await read({});
    expect(again, before);
    expect(again.hashCode, before.hashCode);
    for (final change in <Map<String, Object?>>[
      {'title': 'Another'},
      {'users_count': 123456},
      {
        'contributions': [
          {
            'author': {'id': 99, 'name': 'Someone'},
          },
        ],
      },
      {
        'book_series': [
          {
            'position': 9,
            'series': {'id': 99, 'name': 'A Series'},
          },
        ],
      },
      {
        'audiobooks': [
          {'isbn_13': '9'},
        ],
      },
    ]) {
      expect(await read(change), isNot(before), reason: '$change');
    }
  });

  group('search', () {
    test('keeps the order of the matches', () async {
      hardcover
        ..data({
          'search': {
            'error': null,
            'ids': [3, 1, 2],
          },
        })
        // The second one was merged into another.
        ..data({
          'books': [book(2), book(3)],
        });
      final books = await client.searchBooks('a book by someone', limit: 3);
      expect([for (final book in books) book.id], [3, 2]);
      expect(hardcover.variables, [
        {'text': 'a book by someone', 'limit': 3},
        {
          'ids': [3, 1, 2],
        },
      ]);
    });

    test('ends early without matches', () async {
      hardcover.data({
        'search': {'error': null, 'ids': <Object?>[]},
      });
      expect(await client.searchBooks('nothing'), isEmpty);
      expect(hardcover.requests, hasLength(1));
    });

    test('says when it failed', () {
      hardcover.data({
        'search': {'error': 'Too slow', 'ids': null},
      });
      expect(
        client.searchBooks('a'),
        throwsA(
          isA<HardcoverQueryException>().having(
            (e) => e.message,
            'message',
            'Too slow',
          ),
        ),
      );
    });
  });

  group('a series', () {
    Map<String, Object?> entry(
      int id,
      num? position, {
      String? details,
      bool isCompilation = false,
    }) => {
      'position': position,
      'details': details,
      'compilation': isCompilation,
      'book': book(id),
    };

    Map<String, Object?> series({
      int id = 4,
      int? canonicalId,
      List<Object?> numbered = const [],
      List<Object?> others = const [],
      List<Object?> compilations = const [],
    }) => {
      'id': id,
      'name': 'A Series',
      'canonical_id': canonicalId,
      'is_completed': null,
      'primary_books_count': 2,
      'author': {'id': 3, 'name': 'An Author'},
      'numbered': numbered,
      'others': others,
      'compilations': compilations,
    };

    test('has its books in order, and compilations apart', () async {
      hardcover.data({
        'series_by_pk': series(
          numbered: [
            entry(1, 1, details: '1'),
            entry(2, 1.5, details: '1.5'),
            entry(3, 2, details: '2'),
            // Its book is gone.
            {'position': 3, 'compilation': false, 'book': null},
          ],
          others: [entry(9, null)],
          compilations: [
            entry(20, 1, details: '1-2', isCompilation: true),
            // The same books, but fewer people have it.
            entry(21, 1, details: '1-2', isCompilation: true),
            entry(22, 1, isCompilation: true),
            entry(23, 1, isCompilation: true),
          ],
        ),
      });
      final found = (await client.series(4))!;
      expect((found.id, found.name), (4, 'A Series'));
      expect((found.author?.id, found.mainBookCount), (3, 2));
      expect(found.isCompleted, isNull);
      expect(
        [for (final entry in found.books) (entry.book.id, entry.position)],
        [(1, 1.0), (2, 1.5), (3, 2.0), (9, null)],
      );
      expect(
        [for (final entry in found.compilations) (entry.book.id, entry.label)],
        [(20, '1-2'), (22, null), (23, null)],
      );
      expect(
        [for (final entry in found.books) entry.isMain],
        [true, false, true, false],
      );
      expect(found.compilations.any((entry) => entry.isMain), isFalse);
      expect('${found.page}', 'https://hardcover.app/id/series/4');
    });

    test('is the one that it was merged into', () async {
      hardcover
        ..data({'series_by_pk': series(canonicalId: 5)})
        ..data({'series_by_pk': series(id: 5)});
      expect((await client.series(4))?.id, 5);
      expect(hardcover.variables, [
        {'id': 4},
        {'id': 5},
      ]);
    });

    test('can be missing', () async {
      hardcover.data({'series_by_pk': null});
      expect(await client.series(4), isNull);
    });
  });

  group('the books of an author', () {
    Map<String, Object?> author(
      Iterable<int> ids, {
      int id = 3,
      int? canonicalId,
    }) => {
      'authors_by_pk': {
        'id': id,
        'name': 'Author $id',
        'canonical_id': canonicalId,
        'contributions': [
          for (final id in ids) {'book': book(id)},
        ],
      },
    };

    test('are all of them, each once', () async {
      hardcover
        ..data(author([for (var i = 0; i < 100; i++) i]))
        ..data(author([99, 100]));
      final found = (await client.authorBooks(3))!;
      expect(found.author, const HardcoverAuthor(id: 3, name: 'Author 3'));
      expect(
        [for (final book in found.books) book.id],
        [for (var i = 0; i <= 100; i++) i],
      );
      expect(hardcover.variables, [
        {'id': 3, 'limit': 100, 'offset': 0},
        {'id': 3, 'limit': 100, 'offset': 100},
      ]);
    });

    test('can be only the most popular ones', () async {
      hardcover.data(author([for (var i = 0; i < 100; i++) i]));
      expect((await client.authorBooks(3, limit: 30))?.books, hasLength(30));
      hardcover.data(author([for (var i = 0; i < 100; i++) i]));
      expect((await client.authorBooks(3, limit: 100))?.books, hasLength(100));
      expect(hardcover.variables, hasLength(2));
    });

    test('are those of the author that they were merged into', () async {
      hardcover
        ..data(author([], canonicalId: 5))
        ..data(author([for (var i = 0; i < 100; i++) i], id: 5))
        ..data(author([], id: 5));
      final found = (await client.authorBooks(3))!;
      expect((found.author.id, found.books.length), (5, 100));
      expect(
        [
          for (final variables in hardcover.variables)
            (variables! as Map<String, Object?>)['id'],
        ],
        [3, 5, 5],
      );
    });

    test('can be missing', () async {
      hardcover.data({'authors_by_pk': null});
      expect(await client.authorBooks(3), isNull);
    });
  });

  group('failures', () {
    Future<Object> failure() async {
      try {
        await client.series(4);
      } on Object catch (e) {
        return e;
      }
      fail('It worked');
    }

    test('of the account, its limits, and the server', () async {
      hardcover
        ..answer({
          'error': 'invalid_token',
          'error_description': 'Invalid or expired token',
        }, status: 401)
        ..answer({
          'error': 'insufficient_scope',
          'scope': 'read:catalog',
        }, status: 403)
        ..answer({
          'errors': ['request_exceeds_capacity'],
          'message': 'Too many fields',
        }, status: 403)
        ..answer(
          {'error': 'Too Many Requests'},
          status: 429,
          headers: {'retry-after': '42'},
        )
        ..answer({}, status: 429)
        ..answerText('<html>Bad Gateway</html>', status: 502);
      expect(await failure(), isA<HardcoverUnauthorizedException>());
      expect(
        await failure(),
        isA<HardcoverForbiddenException>()
            .having((e) => e.error, 'error', 'insufficient_scope')
            .having((e) => e.scope, 'scope', 'read:catalog'),
      );
      expect(
        await failure(),
        isA<HardcoverForbiddenException>().having(
          (e) => e.error,
          'error',
          'request_exceeds_capacity',
        ),
      );
      Matcher waits(Duration? time) => isA<HardcoverRateLimitException>()
          .having((e) => e.retryAfter, 'retryAfter', time)
          .having((e) => e.isDaily, 'isDaily', isFalse);
      expect(await failure(), waits(const Duration(seconds: 42)));
      expect(await failure(), waits(null));
      expect(
        await failure(),
        isA<HardcoverServerException>().having(
          (e) => e.statusCode,
          'status',
          502,
        ),
      );
    });

    for (final (headers, isDaily) in [
      ({'ratelimit': '"daily";r=0;t=51234'}, true),
      ({'x-ratelimit-daily-remaining': '0'}, true),
      ({'ratelimit': '"Free";r=0;t=8, "daily";r=4231;t=51234'}, false),
    ]) {
      test('of the limit for the ${isDaily ? 'day' : 'minute'}, by '
          '$headers', () async {
        hardcover.answer({}, status: 429, headers: headers);
        expect(
          await failure(),
          isA<HardcoverRateLimitException>().having(
            (e) => e.isDaily,
            'isDaily',
            isDaily,
          ),
        );
      });
    }

    test('of a query, which are answered with 200', () async {
      hardcover
        ..answer({
          'errors': [
            {
              'message': "field 'titel' not found",
              'extensions': {'code': 'validation-failed', 'path': r'$'},
            },
          ],
        })
        ..answer({'data': null})
        ..answerText('<html>');
      expect(
        await failure(),
        isA<HardcoverQueryException>()
            .having((e) => e.code, 'code', 'validation-failed')
            .having((e) => e.message, 'message', contains('titel')),
      );
      expect(await failure(), isA<HardcoverFormatException>());
      expect(await failure(), isA<HardcoverFormatException>());
    });

    test('of the network, without the token', () async {
      hardcover.fail(const SocketException('No route'));
      final error = await failure();
      expect(
        error,
        isA<HardcoverNetworkException>().having(
          (e) => e.cause,
          'cause',
          isA<SocketException>(),
        ),
      );
      expect('$error', isNot(contains('secret')));
    });

    test('of an answer without what is needed', () async {
      hardcover.data({
        'series_by_pk': {'id': 4},
      });
      expect(await failure(), isA<HardcoverFormatException>());
    });

    test('because it was cancelled', () {
      expect(
        client.series(4, cancelToken: CancelToken()..cancel()),
        throwsA(isA<HardcoverCancelledException>()),
      );
    });
  });

  for (final key in ['Bearer key', ' bearer  key\n', 'key']) {
    test('takes an API key as it was copied: ${key.trim()}', () async {
      hardcover.data({'books': <Object?>[]});
      await HardcoverClient(
        hardcover.dio,
        accessToken: key,
        config: config,
      ).booksById([1]);
      expect(hardcover.requests.single.headers['Authorization'], 'Bearer key');
    });
  }

  test('never sends the token unencrypted', () {
    HardcoverClient at(String url) => HardcoverClient(
      hardcover.dio,
      accessToken: 'a',
      config: HardcoverConfig(userAgent: 'test', apiUrl: url),
    );
    expect(() => at('http://api.hardcover.app'), throwsArgumentError);
    expect(() => at('http://localhost:8080'), returnsNormally);
  });
}
