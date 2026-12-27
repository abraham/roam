import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/engine/database/database.dart';
import 'package:libroam/engine/library/groups.dart';
import 'package:libroam/model/group_view.dart';

void main() {
  StoredBook book(
    String isbn, {
    List<String> authors = const ['Brandon Sanderson'],
    List<String> narrators = const [],
    String? series,
    num? number,
  }) => (
    isbn: isbn,
    title: isbn,
    subtitle: null,
    authors: authors,
    narrators: narrators,
    series: series,
    seriesNumber: number,
    coverUrl: null,
    color: null,
    duration: null,
    download: null,
    progress: null,
    speed: 100,
    hasOwnSpeed: false,
    isArchived: false,
  );

  /// One line for each section.
  List<String> show(GroupId group, List<StoredBook> library) => [
    for (final section in groupView(group, library).sections)
      '${section.series}: ${[for (final entry in section.entries) '${entry.isbn}=${entry.number}'].join(', ')}',
  ];

  test('takes names that are written differently for the same', () {
    String author(String name) => groupKey(GroupKind.author, name);
    expect(author('J.R.R. Tolkien'), author('J. R. R.  Tolkien'));
    expect(author('Jo Nesbø'), author('JO NESBO'));
    expect(author('Jo Nesbø'), isNot(author('Jon Nesbø')));

    String series(String name) => groupKey(GroupKind.series, name);
    expect(series('The Stormlight Archive'), series('Stormlight Archive'));
    expect(series('Foundation Series'), series('Foundation'));
    expect(series('Mistborn'), isNot(series('Mistborn: Wax & Wayne')));
    // Nothing would be left of these.
    expect(series('The Series'), isNot(series('The Other')));
    expect(series('The'), isNotEmpty);
    expect(series('***'), '***');
  });

  test('has a series in its order, with what is not numbered last', () {
    expect(
      show(const GroupId.series('Mistborn'), [
        book('novella', series: 'Mistborn'),
        book('3', series: 'Mistborn', number: 3.0),
        book('other', series: 'Elantris', number: 1),
        book('extra', series: 'Mistborn'),
        book('1', series: 'The Mistborn Series', number: 1.0),
        book('2.5', series: 'mistborn', number: 2.5),
        // Two editions of the same one.
        book('1b', series: 'Mistborn', number: 1),
      ]),
      [
        'null: 1=Book 1, 1b=Book 1, 2.5=Book 2.5, 3=Book 3, novella=null, '
            'extra=null',
      ],
    );
  });

  test('has the books of an author by series', () {
    expect(
      show(const GroupId.author('Brandon Sanderson'), [
        book('alone'),
        book('2', series: 'Mistborn', number: 2),
        book('else', authors: ['Janci Patterson']),
        book('shared', authors: ['Janci Patterson', 'BRANDON SANDERSON']),
        book('1', series: 'Mistborn', number: 1),
        book('w', series: 'Elantris'),
      ]),
      [
        'Elantris: w=null',
        'Mistborn: 1=Book 1, 2=Book 2',
        'null: alone=null, shared=null',
      ],
    );
  });

  test('has the books of a narrator in the order of the library', () {
    expect(
      show(const GroupId(GroupKind.narrator, 'Kate Reading'), [
        book('2', series: 'Mistborn', number: 2, narrators: ['Kate Reading']),
        book('else', authors: ['Kate Reading']),
        book(
          '1',
          series: 'Mistborn',
          number: 1,
          narrators: ['A', 'KATE READING'],
        ),
      ]),
      ['null: 2=null, 1=null'],
    );
  });

  test('can be empty', () {
    expect(show(const GroupId.author('Nobody'), [book('1')]), isEmpty);
    expect(
      show(const GroupId(GroupKind.genre, 'Essays'), [book('1')]),
      isEmpty,
    );
  });
}
