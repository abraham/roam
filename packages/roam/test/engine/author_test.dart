import 'package:flutter_test/flutter_test.dart';
import 'package:hardcover/hardcover.dart';
import 'package:roam/engine/catalog/author.dart';
import 'package:roam/engine/database/database.dart';
import 'package:roam/model/group_view.dart';

import 'stored.dart';

void main() {
  test('finds an author whose name is written differently', () {
    HardcoverAuthor? find(Map<String, List<HardcoverAuthor>> authors) =>
        findAuthor('J. R. R. Tolkien', [
          for (final isbn in authors.keys) storedBook(isbn: isbn),
        ], authors);
    const tolkien = HardcoverAuthor(id: 1, name: 'J.R.R. Tolkien');
    const same = HardcoverAuthor(id: 2, name: 'JRR Tolkien');
    const son = HardcoverAuthor(id: 3, name: 'Christopher Tolkien');
    expect(
      find({
        'a': [son, same],
        'b': [tolkien, son],
        'c': [son, tolkien],
      })?.id,
      1,
    );
    expect(
      find({
        'a': [son],
      }),
      isNull,
    );
  });

  group('the books of an author', () {
    HardcoverBook book(
      int id, {
      String? title,
      List<(int, String, double?)> series = const [],
      int readers = 1000,
      String? released = '2020-06-15',
      bool isAudiobook = true,
      int authors = 1,
      BookKind kind = BookKind.book,
    }) => HardcoverBook(
      id: id,
      title: title ?? 'Book $id',
      authors: [
        for (var i = 1; i <= authors; i++)
          HardcoverAuthor(id: i, name: 'Ann Author$i'),
      ],
      kind: kind,
      series: [
        for (final (id, name, position) in series)
          SeriesPlace(seriesId: id, name: name, position: position),
      ],
      readerCount: readers,
      releaseDate: released == null ? null : DateTime.parse('${released}T00Z'),
      audioIsbns: [if (isAudiobook) '978$id'],
    );

    /// Each section on a line, with the ISBNs of the listener's books, and the others in
    /// brackets. [all] are those of Hardcover, the most popular first.
    List<String> show(
      List<HardcoverBook> all, {
      List<StoredBook> group = const [],
      List<StoredBook> others = const [],
      Map<String, int?> matches = const {},
      Map<int, List<String>> collections = const {},
      Set<int> wishes = const {},
      bool isChosen = false,
    }) {
      final byId = {for (final book in all) book.id: book};
      return [
        for (final GroupSection(:part, :series, :entries) in authorSections(
          all,
          group: group,
          library: [...others, ...group],
          wishes: {for (final id in wishes) id: 'https://libro.test/$id'},
          matches: {
            for (final MapEntry(key: isbn, value: id) in matches.entries)
              isbn: (bookId: id, checkedAt: DateTime(2026), isChosen: isChosen),
          },
          places: {
            for (final MapEntry(key: isbn, value: id) in matches.entries)
              isbn: [
                for (final place in byId[id]?.series ?? const <SeriesPlace>[])
                  (
                    seriesId: place.seriesId,
                    name: place.name,
                    position: place.position,
                    isCompilation: place.isCompilation,
                  ),
              ],
          },
          collections: collections,
          now: DateTime(2026, 12, 27),
        ))
          '${series ?? part?.name}: ${[for (final entry in entries) switch (entry) {
              OwnBook(:final isbn, :final number) => '$isbn=$number',
              WishedBook(:final isbn) => 'wish $isbn',
              MissingBook(:final id, :final number, :final status, :final release, :final wishPage) => '[$id=$number${wishPage == null ? '' : ' wished'}${status == MissingStatus.notOwned ? '' : ' ${status.name}'}${release == null ? '' : ' $release'}]',
            }].join(', ')}',
      ];
    }

    test('have all that are on the wishlist', () {
      // Nobody reads the last one, and it has many authors.
      final all = [book(1), book(2), book(3, readers: 0, authors: 9)];
      expect(show(all), ['null: [1=null], [2=null]']);
      expect(show(all, wishes: {2, 3}), [
        'null: [1=null], [2=null wished], [3=null wished]',
      ]);
    });

    test('are in their series, as Libro.fm calls it if it has one', () {
      const whole = (1, 'The Mistborn Saga', 4.0);
      const part = (2, 'Wax & Wayne', 1.0);
      expect(
        show(
          [
            book(1, series: const [(1, 'The Mistborn Saga', 1)]),
            // The part is the most important one for Hardcover.
            book(4, series: const [part, whole]),
            book(
              5,
              series: const [
                (2, 'Wax & Wayne', 2),
                (1, 'The Mistborn Saga', 5),
              ],
            ),
            book(7, series: const [(3, 'Skyward', 2)]),
            book(8, series: const [(3, 'Skyward', 1)]),
            book(9),
          ],
          group: [
            storedBook(isbn: 'a', series: 'Mistborn', seriesNumber: 1),
            storedBook(isbn: 'alone'),
          ],
          matches: {'a': 1},
        ),
        [
          'Mistborn: a=Book 1, [4=Book 4], [5=Book 5]',
          'Skyward: [8=Book 1], [7=Book 2]',
          'null: alone=null, [9=null]',
        ],
      );
    });

    test('are only a series if there are several, or Libro.fm says so', () {
      expect(
        show(
          [
            book(1, series: const [(1, 'One', 1)]),
            book(2, series: const [(2, 'Two', 1)]),
            book(3),
            book(4, series: const [(4, 'Four', 1)]),
          ],
          group: [
            storedBook(isbn: 'a', series: 'One', seriesNumber: 1),
            storedBook(isbn: 'd'),
          ],
          matches: {'a': 1, 'd': 4},
        ),
        // The number says nothing without the series. The most popular one is first.
        ['One: a=Book 1', 'null: d=null, [2=null], [3=null]'],
      );
    });

    test('are left out if they are not worth it', () {
      expect(
        show([
          book(1, readers: 10000),
          book(2, readers: 50),
          book(3, readers: 49),
          book(4, isAudiobook: false),
          book(5, authors: 4),
          // An anthology.
          book(6, authors: 5),
        ]),
        ['null: [1=null], [2=null], [5=null]'],
      );
      // The main books of a series are there without a known audiobook, but one for each
      // place.
      expect(
        show([
          book(1, series: const [(1, 'S', 1)]),
          book(2, series: const [(1, 'S', 2)], isAudiobook: false),
          book(3, series: const [(1, 'S', 2)], isAudiobook: false),
          book(4, series: const [(1, 'S', 2.5)], isAudiobook: false),
          book(
            5,
            series: const [(1, 'S', 3)],
            isAudiobook: false,
            kind: BookKind.graphicNovel,
          ),
        ]),
        ['S: [1=Book 1], [2=Book 2]'],
      );
    });

    test('that are not out yet are apart, the next one first', () {
      expect(
        show([
          book(1),
          book(
            2,
            released: null,
            series: const [(1, 'S', 9)],
            isAudiobook: false,
          ),
          book(3, released: '2031-01-01'),
          book(4, released: '2027-03-02', isAudiobook: false),
        ]),
        [
          'null: [1=null]',
          'upcoming: [4=null upcoming Mar 2, 2027], [3=null upcoming 2031], '
              '[2=null upcoming]',
        ],
      );
    });

    test('of the listener are never missing too', () {
      final all = [
        book(1, title: 'Legion'),
        book(2, title: 'The Second'),
        book(3, series: const [(1, 'S', 1)]),
        book(4, series: const [(1, 'S', 2)]),
      ];
      expect(
        show(
          all,
          group: [
            // Two editions of the same one. The second one isn't "Legion" for that.
            storedBook(isbn: 'a', title: 'Two', authors: ['Ann Author1']),
            storedBook(
              isbn: 'b',
              title: 'Legion: Skin Deep',
              authors: ['Ann Author1'],
            ),
          ],
          matches: {'a': 2, 'b': 2},
        ),
        ['S: [3=Book 1], [4=Book 2]', 'null: a=null, b=null, [1=null]'],
      );
      List<String> unfound({required bool isChosen}) => show(
        all.sublist(0, 2),
        group: [
          storedBook(isbn: 'a', title: 'The Second', authors: ['Ann Author1']),
        ],
        matches: {'a': null},
        isChosen: isChosen,
      );
      expect(unfound(isChosen: false), ['null: a=null, [1=null]']);
      // Unless the listener said that it is none of them.
      expect(unfound(isChosen: true), ['null: a=null, [1=null], [2=null]']);
      // Libro.fm doesn't say that it is by this author, and there is a box with two more.
      expect(
        show(
          all,
          others: [
            storedBook(isbn: 'a'),
            storedBook(isbn: 'else'),
          ],
          matches: {'a': 1, 'else': 99},
          collections: {
            1: ['1-2'],
          },
        ),
        [
          'S: [3=Book 1 inCollection], [4=Book 2 inCollection]',
          'null: a=null, [2=null]',
        ],
      );
    });
  });
}
