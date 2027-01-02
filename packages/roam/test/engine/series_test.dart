import 'package:flutter_test/flutter_test.dart';
import 'package:hardcover/hardcover.dart';
import 'package:roam/engine/catalog/missing.dart';
import 'package:roam/engine/catalog/series.dart';
import 'package:roam/engine/database/database.dart';
import 'package:roam/model/group_view.dart';

import 'stored.dart';

StoredPlace _place(
  int id,
  String name,
  double? position, {
  bool isCompilation = false,
}) => (
  seriesId: id,
  name: name,
  position: position,
  isCompilation: isCompilation,
);

void main() {
  group('finding a series', () {
    int? find(
      String name,
      Map<num, List<StoredPlace>> places, {
      bool isNumbered = true,
    }) => findSeries(
      name,
      [
        for (final number in places.keys)
          storedBook(
            isbn: '$number',
            series: name,
            seriesNumber: isNumbered ? number : null,
          ),
      ],
      {for (final number in places.keys) '$number': places[number]!},
    );

    test('prefers the same name, and then the same numbers', () {
      expect(
        find('Stormlight Archive', {
          1: [
            _place(9, 'The Cosmere', 1),
            _place(4, 'The Stormlight Archive', 7),
          ],
        }),
        4,
      );
      expect(
        find('Mistborn', {
          4: [
            _place(1, 'Mistborn: Wax & Wayne', 1),
            _place(2, 'The Mistborn Saga', 4),
          ],
        }),
        2,
      );
      // It has another name there.
      expect(
        find('Wayfarers', {
          2: [_place(1, 'All of Them', 12), _place(2, 'A Long Way', 2)],
        }),
        2,
      );
    });

    test('takes none rather than a wrong one', () {
      expect(find('Wax and Wayne', {1: []}), isNull);
      expect(
        find('Wax and Wayne', {
          1: [_place(9, 'The Cosmere', 8)],
        }),
        isNull,
      );
      expect(
        find('Wax and Wayne', {
          1: [_place(9, 'The Cosmere', 1, isCompilation: true)],
        }),
        isNull,
      );
      expect(
        find('Tales', {
          1: [_place(9, 'Stories', null)],
        }, isNumbered: false),
        isNull,
      );
    });
  });

  group('a whole series', () {
    SeriesEntry entry(
      int id,
      double? position, {
      String? label,
      String? title,
      String author = 'Ann Author',
      int readers = 1000,
      String? released = '2020-06-15',
      int? year,
      bool isAudiobook = true,
      bool isCompilation = false,
    }) => SeriesEntry(
      position: position,
      label: label,
      isCompilation: isCompilation,
      book: HardcoverBook(
        id: id,
        title: title ?? 'Book $id',
        authors: [HardcoverAuthor(id: 1, name: author)],
        readerCount: readers,
        releaseDate: released == null
            ? null
            : DateTime.parse('${released}T00Z'),
        releaseYear: year,
        audioIsbns: [if (isAudiobook) '978$id'],
      ),
    );

    /// Each part on a line, with the ISBNs of the listener's books, and the others in
    /// brackets.
    List<String> show(
      List<SeriesEntry> entries, {
      List<StoredBook> group = const [],
      List<StoredBook> others = const [],
      Map<String, int?> matches = const {},
      bool isChosen = false,
      Map<int, String> wishes = const {},
      Map<String, StoredPlace> places = const {},
    }) => [
      for (final GroupSection(:part, :entries) in seriesSections(
        4,
        HardcoverSeries(
          id: 4,
          name: 'A Series',
          books: [...entries.where((entry) => !entry.isCompilation)],
          compilations: [...entries.where((entry) => entry.isCompilation)],
        ),
        group: group,
        library: [...others, ...group],
        wishes: wishes,
        matches: {
          for (final MapEntry(key: isbn, value: id) in matches.entries)
            isbn: (bookId: id, checkedAt: DateTime(2026), isChosen: isChosen),
        },
        places: {
          for (final MapEntry(key: isbn, value: place) in places.entries)
            isbn: [_place(9, 'Another', 1), place],
        },
        now: DateTime(2026, 12, 27, 22),
      ))
        '${part!.name}: ${[for (final entry in entries) switch (entry) {
            OwnBook(:final isbn, :final number) => '$isbn=$number',
            WishedBook(:final isbn) => 'wish $isbn',
            MissingBook(:final id, :final number, :final status, :final release, :final wishPage) => '[$id=$number ${wishPage == null ? '' : 'wished '}${status.name}${release == null ? '' : ' $release'}]',
          }].join(', ')}',
    ];

    test('has the books of the listener between the others', () {
      expect(
        show(
          [entry(1, 1), entry(2, 2), entry(3, 3), entry(4, 2.5)],
          group: [storedBook(isbn: 'a', seriesNumber: 9)],
          // Libro.fm doesn't say that it is in the series.
          others: [
            storedBook(isbn: 'b'),
            storedBook(isbn: 'else'),
          ],
          matches: {'a': 2, 'b': 4, 'else': 99},
        ),
        [
          'main: [1=Book 1 notOwned], a=Book 2, [3=Book 3 notOwned]',
          'others: b=Book 2.5',
        ],
      );
    });

    test('has what is on the wishlist, which it finds like other books', () {
      StoredWish wish(String isbn, String title, [String by = 'Ann Author']) =>
          (isbn: isbn, title: title, authors: [by], coverUrl: null);
      final entries = [
        entry(1, 1, title: 'The First'),
        entry(2, 2, title: 'The Second'),
        entry(3, 3, title: 'The Third'),
        // Nobody reads this one.
        entry(4, 2.5, title: 'A Story', readers: 0),
      ];
      final wishes = findWishes(
        [
          wish('9781', 'The First'),
          // Another edition.
          wish('999', 'The Second: A Novel'),
          wish('998', 'The Third', 'Somebody Else'),
          wish('997', 'A Story'),
        ],
        [for (final entry in entries) entry.book],
      );
      expect(wishes, {
        1: 'https://libro.fm/audiobooks/9781',
        2: 'https://libro.fm/audiobooks/999',
        4: 'https://libro.fm/audiobooks/997',
      });
      const third = '[3=Book 3 notOwned]';
      expect(show(entries), [
        'main: [1=Book 1 notOwned], [2=Book 2 notOwned], $third',
      ]);
      expect(show(entries, wishes: wishes), [
        'main: [1=Book 1 wished notOwned], [2=Book 2 wished notOwned], $third',
        'others: [4=Book 2.5 wished notOwned]',
      ]);
    });

    test('never has a book of the listener as missing too', () {
      final entries = [entry(1, 1), entry(2, 2, title: 'The Second')];
      // Another edition, which Hardcover has as a book of its own.
      expect(
        show(
          entries,
          group: [storedBook(isbn: 'a', title: 'Zwei')],
          matches: {'a': 50},
          places: {'a': _place(4, 'A Series', 2)},
        ),
        ['main: [1=Book 1 notOwned], a=Book 2'],
      );
      // One that wasn't found there.
      expect(
        show(
          entries,
          group: [
            storedBook(isbn: 'a', title: 'The Second', authors: ['Ann Author']),
          ],
        ),
        ['main: [1=Book 1 notOwned], a=Book 2'],
      );
      // Two editions of the same one.
      expect(
        show(
          entries,
          group: [
            storedBook(isbn: 'a'),
            storedBook(isbn: 'b'),
          ],
          matches: {'a': 1, 'b': 1},
        ),
        ['main: a=Book 1, b=Book 1, [2=Book 2 notOwned]'],
      );
    });

    test('keeps what only Libro.fm says is in it', () {
      expect(
        show(
          [entry(1, 1), entry(3, 3)],
          group: [
            storedBook(isbn: 'none', title: 'Unknown'),
            storedBook(isbn: 'two', title: 'Unknown', seriesNumber: 2),
          ],
        ),
        [
          'main: [1=Book 1 notOwned], two=Book 2, [3=Book 3 notOwned]',
          'others: none=null',
        ],
      );
    });

    test('believes the listener more than a title', () {
      List<String> showChosen(int? id) => show(
        [entry(1, 1, title: 'One'), entry(2, 2, title: 'Two')],
        group: [
          storedBook(isbn: 'a', title: 'One', authors: ['Ann Author']),
        ],
        matches: {'a': id},
        isChosen: true,
      );
      expect(showChosen(2), ['main: [1=Book 1 notOwned], a=Book 2']);
      const none = [
        'main: [1=Book 1 notOwned], [2=Book 2 notOwned]',
        'others: a=null',
      ];
      expect(showChosen(null), none);
      expect(showChosen(99), none);
    });

    test('has what is not out yet on its own, and says when it will be', () {
      expect(
        show(
          [
            entry(1, 1, released: '2026-12-27'),
            entry(2, 2, released: '2026-12-28', isAudiobook: false),
            // Only the year is known.
            entry(3, 3, released: '2031-01-01'),
            entry(4, 4, released: null, year: 2028),
            entry(5, 5, released: null, isAudiobook: false),
            entry(6, 6, released: null),
            entry(7, 7, released: null, year: 2026),
            entry(8, 2.5, released: '2027-03-02', isAudiobook: false),
            entry(9, 9, released: '2027-03-02'),
          ],
          // Libro.fm can already have it.
          others: [storedBook(isbn: 'nine')],
          matches: {'nine': 9},
        ),
        [
          'main: [1=Book 1 notOwned], [6=Book 6 notOwned], '
              '[7=Book 7 notOwned], nine=Book 9',
          'upcoming: [2=Book 2 upcoming Dec 28, 2026], '
              '[8=Book 2.5 upcoming Mar 2, 2027], [3=Book 3 upcoming 2031], '
              '[4=Book 4 upcoming 2028], [5=Book 5 upcoming]',
        ],
      );
    });

    test('leaves out side stories without an audiobook or readers', () {
      expect(
        show(
          [
            entry(1, 1, readers: 10000),
            // The main books are all there.
            entry(2, 2, readers: 0, isAudiobook: false),
            entry(3, 0, readers: 50),
            entry(4, 1.5, readers: 49),
            entry(5, null, isAudiobook: false),
            entry(6, null),
            entry(7, 2.1, readers: 1, isAudiobook: false),
          ],
          others: [storedBook(isbn: 'seven')],
          matches: {'seven': 7},
        ),
        [
          'main: [1=Book 1 notOwned], [2=Book 2 notOwned]',
          'others: [3=Book 0 notOwned], seven=Book 2.1, [6=null notOwned]',
        ],
      );
    });

    test('knows what is in the collections of the listener', () {
      final entries = [
        for (var i = 1; i <= 6; i++) entry(i, i.toDouble()),
        entry(7, 2.5),
        entry(10, 1, label: '1-3, 5', isCompilation: true),
        entry(11, 4, label: '4-6', isCompilation: true),
        // Hardcover doesn't say that this one is a collection.
        entry(12, 0, label: '0-6'),
      ];
      expect(
        show(
          entries,
          group: [
            storedBook(isbn: 'some'),
            storedBook(isbn: 'two'),
          ],
          matches: {'some': 10, 'two': 2},
        ),
        [
          'main: [1=Book 1 inCollection], two=Book 2, [3=Book 3 inCollection], '
              '[4=Book 4 notOwned], [5=Book 5 inCollection], '
              '[6=Book 6 notOwned]',
          'others: [7=Book 2.5 notOwned]',
          'collections: some=Books 1–3, 5',
        ],
      );
      // One that Hardcover leaves out, since another has the same books.
      expect(
        show(
          [entry(1, 1)],
          others: [storedBook(isbn: 'box')],
          matches: {'box': 99},
          places: {'box': _place(4, 'A Series', 1, isCompilation: true)},
        ),
        ['main: [1=Book 1 notOwned]', 'collections: box=null'],
      );
    });
  });
}
