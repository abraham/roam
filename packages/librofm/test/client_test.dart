import 'package:librofm/librofm.dart';
import 'package:test/test.dart';

import 'fake_libro_fm.dart';

void main() {
  late FakeLibroFm libroFm;
  late LibroFmClient client;

  setUp(() {
    libroFm = FakeLibroFm();
    client = LibroFmClient(libroFm.dio, accessToken: 'token', config: config);
  });

  Map<String, Object?> page(int total, List<Map<String, Object?>> books) => {
    'total_pages': total,
    'audiobooks': books,
  };

  group('library', () {
    test('reads every page, and each book once', () async {
      libroFm
        ..answer(
          page(2, [
            {'isbn': 1, 'title': 'One'},
            {'isbn': 2, 'title': 'Two'},
          ]),
        )
        ..answer(
          page(2, [
            {'isbn': 2, 'title': 'Two'},
            {'isbn': 3, 'title': 'Three'},
          ]),
        );

      final books = await client.library();

      expect(books.map((b) => b.isbn), ['1', '2', '3']);
      expect(libroFm.requests.map((r) => '${r.uri}'), [
        'https://libro.fm/api/v12/library?page=1',
        'https://libro.fm/api/v12/library?page=2',
      ]);
      expect(libroFm.requests.first.headers['Authorization'], 'Bearer token');
    });

    test('has the other books when one has no title', () async {
      libroFm.answer(
        page(1, [
          {'isbn': 1, 'title': 'One'},
          {'isbn': 2, 'title': ''},
          {'isbn': 3},
        ]),
      );
      expect((await client.library()).map((b) => b.title), ['One', '', '']);
    });

    test('is empty when nothing was bought', () async {
      libroFm.answer(page(0, []));
      expect(await client.library(), isEmpty);
    });

    test('throws instead of returning some of the pages', () {
      libroFm
        ..answer(
          page(2, [
            {'isbn': 1, 'title': 'One'},
          ]),
        )
        ..answer({}, status: 500);
      expect(client.library(), throwsA(isA<LibroFmServerException>()));
    });

    for (final (name, json) in [
      ('page count', {'audiobooks': <Object?>[]}),
      (
        'ISBN',
        {
          'total_pages': 1,
          'audiobooks': [
            {'title': 'One'},
          ],
        },
      ),
    ]) {
      test('throws when the $name is missing', () {
        libroFm.answer(json);
        expect(client.library(), throwsA(isA<LibroFmFormatException>()));
      });
    }

    test('stops between pages when it is cancelled', () async {
      final cancelToken = CancelToken();
      libroFm
        ..answer(
          page(2, [
            {'isbn': 1, 'title': 'One'},
          ]),
        )
        ..onRequest = cancelToken.cancel;

      await expectLater(
        client.library(cancelToken: cancelToken),
        throwsA(isA<LibroFmCancelledException>()),
      );
      expect(libroFm.requests, hasLength(1));
    });

    test('reads a complete book', () async {
      libroFm.answer(
        page(1, [
          {
            'isbn': 9780593825969,
            'title': 'A Book',
            'subtitle': 'A Subtitle',
            'authors': ['An Author'],
            'series': 'A Series',
            'series_num': 1.5,
            'description': '<b>Good</b>',
            'publisher': 'A Publisher',
            'publication_date': '2025-07-15T00:00:00.000Z',
            'genres': [
              {'id': 5, 'name': 'Fiction'},
            ],
            'abridged': false,
            'cover_url': '//covers.libro.fm/9780593825969_1120.jpg',
            'audiobook_info': {
              'narrators': ['A Narrator'],
              'duration': 35585,
              'size_bytes': 232869290,
              'track_count': 38,
              'audio_language': 'eng',
            },
            'user_metadata': {
              'track_index': 3,
              'track_seconds': 120.5,
              'finished': false,
              'hidden': true,
              'added_at': '2026-01-01T00:00:00.000Z',
              'last_touched_at': '2026-09-15T13:44:12.345Z',
              'changed_at': '2026-09-15T13:44:13.000Z',
            },
          },
        ]),
      );

      final book = (await client.library()).single;

      expect(book.isbn, '9780593825969');
      expect(book.subtitle, 'A Subtitle');
      expect(book.authors, ['An Author']);
      expect(book.narrators, ['A Narrator']);
      expect(book.series, 'A Series');
      expect(book.seriesNumber, 1.5);
      expect(book.publicationDate, DateTime.utc(2025, 7, 15));
      expect(book.genres, ['Fiction']);
      expect(
        '${book.coverUrl}',
        'https://covers.libro.fm/9780593825969_1120.jpg',
      );
      expect(book.duration, const Duration(seconds: 35585));
      expect(book.sizeInBytes, 232869290);
      expect(book.trackCount, 38);
      final state = book.state!;
      expect(state.position!.trackIndex, 3);
      expect(state.position!.offset, const Duration(milliseconds: 120500));
      expect(state.isFinished, isFalse);
      expect(state.isArchived, isTrue);
      expect(state.listenedAt, DateTime.utc(2026, 9, 15, 13, 44, 12, 345));
    });

    test('accepts books with missing or strange details', () async {
      libroFm.answer(
        page(1, [
          {
            'isbn': '1',
            'title': 'One',
            'authors': null,
            'series_num': '2',
            'cover_url': '::bad',
            'publication_date': 'soon',
            'user_metadata': {'track_index': null},
          },
        ]),
      );

      final book = (await client.library()).single;

      expect(book.authors, isEmpty);
      expect(book.seriesNumber, 2);
      expect(book.coverUrl, isNull);
      expect(book.publicationDate, isNull);
      expect(book.duration, isNull);
      expect(book.state!.position, isNull);
    });
  });

  group('the wishlist', () {
    Map<String, Object?> page(int total, List<int> isbns) => {
      'user_info': {'signed_in': true},
      'audiobook_collection': {
        'page': 1,
        'total_pages': total,
        'audiobooks': [
          for (final isbn in isbns)
            {
              'isbn': isbn,
              'title': 'Book $isbn',
              'authors': ['An Author'],
              'cover_url': '//covers.libro.fm/$isbn.jpg',
              'audiobook_info': {
                'narrators': ['A Narrator'],
              },
            },
        ],
      },
    };

    test('has the books of every page, each once', () async {
      libroFm
        ..answer(page(2, [1, 2]))
        ..answer(page(2, [2, 3]));
      final books = await client.wishlist();
      expect([for (final book in books) book.isbn], ['1', '2', '3']);
      expect(books.first.authors, ['An Author']);
      expect('${books.first.coverUrl}', 'https://covers.libro.fm/1.jpg');
      expect(books.first.state, isNull);
      expect(
        [for (final request in libroFm.requests) '${request.uri}'],
        [
          for (final page in [1, 2])
            'https://libro.fm/api/v12/explore/wishlist?page=$page',
        ],
      );
    });

    test('is not taken for empty when the answer is another one', () {
      libroFm.answer({'data': <String, Object?>{}});
      expect(client.wishlist(), throwsA(isA<LibroFmFormatException>()));
    });
  });

  group('listener state', () {
    Future<BookState?> read(Object? state) async {
      libroFm.answer(
        page(1, [
          {'isbn': 1, 'title': 'One', 'user_metadata': state},
        ]),
      );
      return (await client.library()).single.state;
    }

    for (final (key, value) in [
      ('track_index', '3'),
      ('track_seconds', 'soon'),
      ('finished', 1),
      ('hidden', 1),
      ('last_touched_at', 'soon'),
      ('changed_at', 'soon'),
    ]) {
      test('throws when $key is malformed', () {
        expect(
          read({'track_index': 1, key: value}),
          throwsA(isA<LibroFmFormatException>()),
        );
      });
    }

    test('throws when all of it is malformed', () {
      expect(read('none'), throwsA(isA<LibroFmFormatException>()));
    });

    test('does not take adding a book for listening to it', () async {
      final state = await read({
        'track_index': null,
        'track_seconds': 0.0,
        'added_at': '2026-12-17T17:20:28.295Z',
        'last_touched_at': '2026-12-17T17:20:28.295Z',
        'changed_at': null,
      });
      expect(state!.addedAt, isNotNull);
      expect(state.listenedAt, isNull);
    });

    const bookmark = {
      'uuid': '00000000-0000-4000-8000-000000000000',
      'track_index': 6,
      'track_seconds': 7.5,
      'note': '',
      'created_at': '2026-01-31T12:00:00.000Z',
      'changed_at': '2026-01-31T12:00:01.000Z',
    };

    test('has the bookmarks', () async {
      final state = await read({
        'bookmarks': [
          bookmark,
          {...bookmark, 'note': 'Good', 'changed_at': null},
        ],
      });
      final position = ListeningPosition(
        trackIndex: 6,
        offset: const Duration(milliseconds: 7500),
      );
      expect(state!.bookmarks, [
        Bookmark(
          id: '00000000-0000-4000-8000-000000000000',
          position: position,
          createdAt: DateTime.utc(2026, 1, 31, 12),
          changedAt: DateTime.utc(2026, 1, 31, 12, 0, 1),
        ),
        Bookmark(
          id: '00000000-0000-4000-8000-000000000000',
          position: position,
          note: 'Good',
          createdAt: DateTime.utc(2026, 1, 31, 12),
          changedAt: DateTime.utc(2026, 1, 31, 12),
        ),
      ]);
      expect((await read({'bookmarks': <Object>[]}))!.bookmarks, isEmpty);
    });

    test('does not say which bookmarks there are if it cannot read all '
        'of them', () async {
      for (final broken in [
        'none',
        [bookmark, 1],
        [
          bookmark,
          {...bookmark, 'track_index': null},
        ],
        [
          {...bookmark, 'track_seconds': 'soon'},
        ],
      ]) {
        final state = await read({'track_index': 1, 'bookmarks': broken});
        expect(state!.position, isNotNull);
        expect(state.bookmarks, isNull);
      }
      expect((await read({'track_index': 1}))!.bookmarks, isNull);
    });

    test('does not guess whether the book is hidden', () async {
      expect((await read({'track_index': 1}))!.isArchived, isNull);
    });
  });

  test('takes dates without a time zone to be UTC', () async {
    libroFm.answer(
      page(1, [
        {
          'isbn': 1,
          'title': 'One',
          'publication_date': '2025-07-15',
          'user_metadata': {
            'track_index': 0,
            'last_touched_at': '2026-09-15T13:44:12.345',
            'changed_at': '2026-09-15T13:44:12+02:00',
          },
        },
      ]),
    );

    final book = (await client.library()).single;

    expect(book.publicationDate, DateTime.utc(2025, 7, 15));
    expect(book.state!.listenedAt, DateTime.utc(2026, 9, 15, 13, 44, 12, 345));
    expect(book.state!.changedAt, DateTime.utc(2026, 9, 15, 11, 44, 12));
  });

  group('comparing books', () {
    Map<String, Object?> json() => {
      'isbn': 1,
      'title': 'One',
      'authors': ['An Author'],
      'genres': [
        {'name': 'Fiction'},
      ],
      'audiobook_info': {
        'narrators': ['A Narrator'],
      },
      'user_metadata': {'track_index': 1, 'track_seconds': 5},
    };

    test('finds no difference when nothing changed', () {
      expect(Book.fromJson(json()), Book.fromJson(json()));
      expect(Book.fromJson(json()).hashCode, Book.fromJson(json()).hashCode);
    });

    test('says which book it is when it is printed', () {
      expect('${Book.fromJson(json())}', 'Book(1, One)');
    });

    for (final change in <Map<String, Object?>>[
      {'isbn': 2},
      {'title': 'Two'},
      {'subtitle': 'A Subtitle'},
      {
        'authors': ['Another Author'],
      },
      {'series': 'A Series'},
      {'series_num': 1},
      {'description': 'Good'},
      {'publisher': 'A Publisher'},
      {'publication_date': '2025-07-15'},
      {'genres': null},
      {'abridged': true},
      {'cover_url': '//covers.test/1.jpg'},
      for (final info in <Map<String, Object?>>[
        {'narrators': null},
        {'audio_language': 'eng'},
        {'duration': 1},
        {'size_bytes': 1},
        {'track_count': 1},
      ])
        {
          'audiobook_info': {
            'narrators': ['A Narrator'],
            ...info,
          },
        },
      for (final state in <Map<String, Object?>>[
        {'track_index': 2},
        {'track_seconds': 6},
        {'finished': true},
        {'hidden': false},
        {'added_at': '2026-01-01T00:00:00Z'},
        {'last_touched_at': '2026-01-01T00:00:00Z'},
        {'changed_at': '2026-01-01T00:00:00Z'},
      ])
        {
          'user_metadata': {'track_index': 1, 'track_seconds': 5, ...state},
        },
    ]) {
      test('notices $change', () {
        expect(
          Book.fromJson({...json(), ...change}),
          isNot(Book.fromJson(json())),
        );
      });
    }
  });

  group('downloads', () {
    test('reads parts, and tracks in playing order', () async {
      libroFm.answer({
        'parts': [
          {'url': 'https://cdn.test/1.zip?signature=x', 'size_bytes': 10},
        ],
        'tracks': [
          {
            'number': 2,
            'chapter_title': 'Two',
            'length_sec': 439,
            'length_msec': 438671,
          },
          {'number': 1, 'chapter_title': null, 'length_sec': 30},
        ],
        'expires_at': '2026-12-26T12:00:00Z',
      });

      final manifest = (await client.mp3Manifest('978'))!;

      expect(
        '${libroFm.requests.single.uri}',
        'https://libro.fm/api/v10/download-manifest?isbn=978',
      );
      expect('${manifest.parts.single.url}', contains('signature=x'));
      // Anyone could download the book with a link from a log.
      expect('$manifest ${manifest.parts}', isNot(contains('cdn.test')));
      expect(manifest.tracks.map((t) => t.chapterTitle), [null, 'Two']);
      expect(manifest.tracks.map((t) => t.duration), const [
        Duration(seconds: 30),
        Duration(milliseconds: 438671),
      ]);
      expect(manifest.expiresAt, DateTime.utc(2026, 12, 26, 12));
    });

    test('refuses insecure links', () {
      libroFm.answer({
        'parts': [
          {'url': 'http://cdn.test/1.zip'},
        ],
        'tracks': <Object?>[],
      });
      expect(client.mp3Manifest('978'), throwsA(isA<LibroFmFormatException>()));
    });

    Map<String, Object?> manifest(List<String> urls) => {
      'parts': [
        for (final url in urls) {'url': url, 'size_bytes': 10},
      ],
      'tracks': <Object?>[],
      'expires_at': '2026-12-26T12:00:00Z',
    };

    test('finds the M4B file', () async {
      libroFm.answer(manifest(['https://cdn.test/A+Book.m4b?signature=x']));

      final m4b = (await client.m4bManifest('978'))!;

      expect(libroFm.requests.single.uri.queryParameters, {
        'isbn': '978',
        'format': 'm4b',
      });
      expect(
        '${m4b.parts.single.url}',
        'https://cdn.test/A+Book.m4b?signature=x',
      );
      expect(m4b.parts.single.sizeInBytes, 10);
      expect(m4b.expiresAt, DateTime.utc(2026, 12, 26, 12));
    });

    for (final (name, urls) in [
      ('zips', ['https://cdn.test/1.zip?name=book.m4b']),
      ('nothing', <String>[]),
    ]) {
      test('has no M4B file when the answer has $name', () async {
        libroFm.answer(manifest(urls));
        expect(await client.m4bManifest('978'), isNull);
      });
    }

    test('has no files when they are not found', () async {
      libroFm
        ..answer({}, status: 404, headers: {'server': 'nginx'})
        ..answer({}, status: 404, headers: {'server': 'nginx'});
      expect(await client.m4bManifest('978'), isNull);
      expect(await client.mp3Manifest('978'), isNull);
    });

    test('does not mistake being blocked for a missing M4B file', () {
      libroFm.answerText('', status: 404, headers: {'server': 'awselb/2.0'});
      expect(
        client.m4bManifest('978'),
        throwsA(isA<LibroFmBlockedException>()),
      );
    });
  });

  group('a position in the whole book', () {
    DownloadManifest audio(List<int?> seconds) => DownloadManifest(
      parts: const [],
      tracks: [
        for (final (index, length) in seconds.indexed)
          Track(
            number: index + 1,
            duration: length == null ? null : Duration(seconds: length),
          ),
      ],
    );
    ListeningPosition at(int track, int seconds) => ListeningPosition(
      trackIndex: track,
      offset: Duration(seconds: seconds),
    );

    test('is the same place as in its track', () {
      final manifest = audio([10, 0, 300]);
      for (final (time, position) in [
        (0, at(0, 0)),
        (9, at(0, 9)),
        // Where one track ends, the next one starts. An empty one has no place.
        (10, at(2, 0)),
        (110, at(2, 100)),
        // The file is longer than its tracks.
        (320, at(2, 310)),
      ]) {
        expect(manifest.positionAt(Duration(seconds: time)), position);
        expect(manifest.timeOf(position), Duration(seconds: time));
      }
      expect(manifest.positionAt(const Duration(seconds: -1)), at(0, 0));
    });

    test('is not known in other audio', () {
      final manifest = audio([10, 300]);
      expect(manifest.timeOf(at(2, 0)), isNull);
      expect(manifest.timeOf(at(-1, 0)), isNull);
      expect(manifest.timeOf(at(0, 70)), const Duration(seconds: 70));
      expect(manifest.timeOf(at(0, 71)), isNull);
      expect(audio([]).timeOf(at(0, 0)), isNull);
      expect(audio([]).positionAt(Duration.zero), isNull);
    });

    test('is not guessed when the length of a track is missing', () {
      final manifest = audio([10, null, 300]);
      expect(manifest.timeOf(at(1, 5)), const Duration(seconds: 15));
      expect(manifest.timeOf(at(2, 5)), isNull);
      expect(manifest.positionAt(const Duration(seconds: 5)), at(0, 5));
      expect(manifest.positionAt(const Duration(seconds: 15)), isNull);
      // Nothing comes after the last one.
      expect(
        audio([10, null]).positionAt(const Duration(seconds: 15)),
        at(1, 5),
      );
    });
  });

  group('bookState', () {
    test('reads the state of one book', () async {
      libroFm.answer({
        'user_metadata': {
          'track_index': 6,
          'track_seconds': 303.029,
          'finished': true,
          'hidden': false,
        },
      });

      final state = await client.bookState('978');

      expect(
        '${libroFm.requests.single.uri}',
        'https://libro.fm/api/v12/users/metadata/by_isbn/978',
      );
      expect(
        state,
        const BookState(
          position: ListeningPosition(
            trackIndex: 6,
            offset: Duration(milliseconds: 303029),
          ),
          isFinished: true,
          isArchived: false,
        ),
      );
    });

    test('is null when the book is not found', () async {
      libroFm.answer({}, status: 404, headers: {'server': 'nginx'});
      expect(await client.bookState('978'), isNull);
    });

    test('throws when the state is missing', () {
      libroFm.answer(<String, Object?>{});
      expect(client.bookState('978'), throwsA(isA<LibroFmFormatException>()));
    });
  });

  group('updateBooks', () {
    test('sends when and where the listener was', () async {
      libroFm.answer({
        'updated_isbns': [9780593825969],
      });

      final result = await client.updateBooks([
        BookUpdate(
          isbn: '9780593825969',
          position: const ListeningPosition(
            trackIndex: 2,
            offset: Duration(milliseconds: 12500),
          ),
          listenedAt: DateTime.utc(2026, 9, 15, 13, 44, 12, 345, 678),
          isArchived: true,
        ),
      ]);

      expect(
        result,
        const UpdateResult(updated: {'9780593825969'}, ignored: {}),
      );
      final request = libroFm.requests.single;
      expect(request.uri.path, '/api/v12/library/sync_library');
      expect(request.data, {
        'audiobooks': [
          {
            'isbn': 9780593825969,
            'hide': true,
            'finished': null,
            'track_index': 2,
            'track_seconds': 12.5,
            'last_touched_at': '2026-09-15T13:44:12.345Z',
            'changed_at': '2026-09-15T13:44:12.345Z',
          },
        ],
      });
    });

    test('can change a book without listening to it', () async {
      libroFm.answer({
        'updated_isbns': [978],
      });
      await client.updateBooks([
        BookUpdate(
          isbn: '978',
          position: const ListeningPosition(
            trackIndex: 0,
            offset: Duration.zero,
          ),
          listenedAt: DateTime.utc(2026),
          changedAt: DateTime.utc(2026, 2),
          isArchived: true,
        ),
      ]);
      expect(
        libroFm.requests.single.data,
        containsPair('audiobooks', [
          allOf(
            containsPair('last_touched_at', '2026-01-01T00:00:00.000Z'),
            containsPair('changed_at', '2026-02-01T00:00:00.000Z'),
          ),
        ]),
      );
    });

    BookUpdate update(String isbn, {bool? isFinished}) => BookUpdate(
      isbn: isbn,
      isFinished: isFinished,
      position: const ListeningPosition(trackIndex: 0, offset: Duration.zero),
      listenedAt: DateTime.utc(2026),
      isArchived: false,
    );

    group('with an update of a book', () {
      final played = BookState(
        position: const ListeningPosition(
          trackIndex: 3,
          offset: Duration(seconds: 9),
        ),
        isArchived: true,
        listenedAt: DateTime.utc(2026),
        changedAt: DateTime.utc(2026, 2),
      );
      final at = DateTime.utc(2026, 3);
      Book book(BookState? state) =>
          Book(isbn: '978', title: 'A Book', state: state);

      test('keeps the place and the time of listening when it is finished', () {
        expect(
          BookUpdate.of(book(played), at: at, isFinished: true),
          BookUpdate(
            isbn: '978',
            position: played.position!,
            listenedAt: played.listenedAt!,
            changedAt: at,
            isArchived: true,
            isFinished: true,
          ),
        );
      });

      test('stays archived when the listener goes on', () {
        const position = ListeningPosition(
          trackIndex: 4,
          offset: Duration.zero,
        );
        expect(
          BookUpdate.of(book(played), at: at, position: position),
          BookUpdate(
            isbn: '978',
            position: position,
            listenedAt: at,
            isArchived: true,
          ),
        );
      });

      test('prefers a state that is newer than the one of the book', () {
        final update = BookUpdate.of(
          book(const BookState(isArchived: false)),
          state: played,
          at: at,
          isFinished: true,
        );
        expect((update.position, update.isArchived), (played.position, true));
      });

      test('starts a book that was never played', () {
        final update = BookUpdate.of(
          book(const BookState(isArchived: false)),
          at: at,
          isArchived: true,
        );
        expect(
          update.position,
          const ListeningPosition(trackIndex: 0, offset: Duration.zero),
        );
        expect((update.listenedAt, update.isArchived), (at, true));
      });

      test('never guesses whether it is archived', () {
        for (final state in [null, const BookState()]) {
          expect(
            () => BookUpdate.of(book(state), at: at, isFinished: true),
            throwsA(isA<LibroFmFormatException>()),
          );
          expect(
            BookUpdate.of(book(state), at: at, isArchived: false).isArchived,
            isFalse,
          );
        }
      });
    });

    for (final isFinished in [true, false]) {
      test('sends finished $isFinished as a string', () async {
        libroFm.answer({'updated_isbns': <Object?>[]});
        await client.updateBooks([update('978', isFinished: isFinished)]);
        expect(
          libroFm.requests.single.data,
          containsPair('audiobooks', [containsPair('finished', '$isFinished')]),
        );
      });
    }

    for (final isbn in ['B00X', '0593825969', '0x1F']) {
      test('sends the ISBN $isbn as it is', () async {
        libroFm.answer({'updated_isbns': <Object?>[]});
        await client.updateBooks([update(isbn)]);
        expect(
          libroFm.requests.single.data,
          containsPair('audiobooks', [containsPair('isbn', isbn)]),
        );
      });
    }

    test('says which updates were ignored', () async {
      libroFm.answer({
        'updated_isbns': [2],
      });
      expect(
        await client.updateBooks([update('1'), update('2'), update('3')]),
        const UpdateResult(updated: {'2'}, ignored: {'1', '3'}),
      );
    });

    for (final position in const [
      ListeningPosition(trackIndex: -1, offset: Duration.zero),
      ListeningPosition(trackIndex: 0, offset: Duration(seconds: -1)),
    ]) {
      test('sends nothing with a $position', () async {
        await expectLater(
          client.updateBooks([
            update('1'),
            BookUpdate(
              isbn: '2',
              position: position,
              listenedAt: DateTime.utc(2026),
              isArchived: false,
            ),
          ]),
          throwsArgumentError,
        );
        expect(libroFm.requests, isEmpty);
      });
    }

    test('throws when the answer does not say what was updated', () {
      libroFm.answer(<String, Object?>{});
      expect(
        client.updateBooks([update('978')]),
        throwsA(isA<LibroFmFormatException>()),
      );
    });

    test('sends nothing when there is nothing to sync', () async {
      expect(
        await client.updateBooks([]),
        const UpdateResult(updated: {}, ignored: {}),
      );
      expect(libroFm.requests, isEmpty);
    });
  });

  group('timeouts', () {
    test('are set when the Dio has none', () async {
      libroFm.answer({'updated_isbns': <Object?>[]});
      await client.updateBooks([
        BookUpdate(
          isbn: '978',
          position: const ListeningPosition(
            trackIndex: 0,
            offset: Duration.zero,
          ),
          listenedAt: DateTime.utc(2026),
          isArchived: false,
        ),
      ]);
      final request = libroFm.requests.single;
      const expected = Duration(seconds: 30);
      expect(request.connectTimeout, expected);
      expect(request.sendTimeout, expected);
      expect(request.receiveTimeout, expected);
    });

    test('of the Dio are kept', () async {
      const timeout = Duration(seconds: 5);
      final dio = libroFm.dio
        ..options.connectTimeout = timeout
        ..options.receiveTimeout = timeout;
      libroFm.answer({'resource_owner_id': 42});
      await LibroFmClient(
        dio,
        accessToken: 'token',
        config: config,
      ).accountId();
      expect(libroFm.requests.single.connectTimeout, timeout);
      expect(libroFm.requests.single.receiveTimeout, timeout);
    });
  });

  group('base URL', () {
    LibroFmClient withBaseUrl(String baseUrl) => LibroFmClient(
      libroFm.dio,
      accessToken: 'token',
      config: LibroFmConfig(userAgent: 'test', baseUrl: baseUrl),
    );

    for (final url in [
      'http://libro.fm',
      'http://localhost.libro.fm',
      'libro.fm',
      'https://',
      'https://libro.fm?a=b',
    ]) {
      test('cannot be $url', () {
        expect(() => withBaseUrl(url), throwsArgumentError);
      });
    }

    for (final (url, expected) in [
      ('https://libro.fm/', 'https://libro.fm/oauth/token/info'),
      ('http://localhost:8080', 'http://localhost:8080/oauth/token/info'),
      ('http://[::1]:8080', 'http://[::1]:8080/oauth/token/info'),
    ]) {
      test('can be $url', () async {
        libroFm.answer({'resource_owner_id': 42});
        await withBaseUrl(url).accountId();
        expect('${libroFm.requests.single.uri}', expected);
      });
    }
  });

  test('signs out with its own token', () async {
    libroFm.answer(<String, Object?>{});
    await client.signOut();
    final request = libroFm.requests.single;
    expect((request.method, request.uri.path), ('POST', '/oauth/revoke'));
    expect(request.data, {'token': 'token'});
  });

  test('finds the account ID', () async {
    libroFm.answer({'resource_owner_id': 42, 'scope': <Object?>[]});
    expect(await client.accountId(), '42');
    expect(libroFm.requests.single.uri.path, '/oauth/token/info');
  });

  group('failures:', () {
    test('a rejected token', () {
      libroFm.answer(
        {'error': 'Not authorized.'},
        status: 401,
        headers: {'server': 'nginx/1.28.0'},
      );
      expect(client.accountId(), throwsA(isA<LibroFmUnauthorizedException>()));
    });

    test('a rejected token, with a repeated header', () {
      libroFm.answer(
        {},
        status: 401,
        headers: {
          'www-authenticate': 'Basic realm="x"\nBearer error="invalid_token"',
        },
      );
      expect(
        client.accountId(),
        throwsA(
          isA<LibroFmUnauthorizedException>().having(
            (e) => e.error,
            'error',
            'invalid_token',
          ),
        ),
      );
    });

    for (final server in ['nginx', 'awselb/2.0']) {
      test('too many requests, according to $server', () {
        libroFm.answer(
          {},
          status: 429,
          headers: {'server': server, 'retry-after': '30'},
        );
        expect(
          client.accountId(),
          throwsA(
            isA<LibroFmServerException>().having(
              (e) => e.retryAfter,
              'retryAfter',
              const Duration(seconds: 30),
            ),
          ),
        );
      });
    }

    test('a timeout of the load balancer is not being blocked', () {
      libroFm.answerText('', status: 408, headers: {'server': 'awselb/2.0'});
      expect(client.accountId(), throwsA(isA<LibroFmServerException>()));
    });

    test('an outage of the load balancer is not being blocked', () {
      libroFm.answerText(
        '<html>',
        status: 503,
        headers: {'server': 'awselb/2.0'},
      );
      expect(client.accountId(), throwsA(isA<LibroFmServerException>()));
    });

    test('an answer that is not JSON', () {
      libroFm.answerText('<html>');
      expect(client.accountId(), throwsA(isA<LibroFmFormatException>()));
    });
  });
}
