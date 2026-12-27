import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/engine/database/database.dart';
import 'package:libroam/engine/library/order.dart';
import 'package:libroam/model/settings.dart';

void main() {
  StoredBook book(
    String title, {
    String? author,
    String? series,
    num? number,
    int? playedAt,
    int? markedAt,
    int track = 1,
  }) => (
    isbn: title,
    title: title,
    subtitle: null,
    authors: [?author],
    narrators: const [],
    series: series,
    seriesNumber: number,
    coverUrl: null,
    color: null,
    duration: null,
    download: null,
    progress: playedAt == null && markedAt == null
        ? null
        : (
            position: (track: track, offset: Duration.zero),
            time: null,
            duration: null,
            listenedAt: DateTime.utc(2026, 1, playedAt ?? markedAt!),
            changedAt: DateTime.utc(2026),
            isFinished: false,
            isSynced: true,
            isBeforeSync: false,
            movedAt: playedAt == null ? null : DateTime.utc(2026, 1, playedAt),
            isFinishNew: false,
            wantsHidden: null,
          ),
    speed: 100,
    hasOwnSpeed: false,
    isArchived: false,
  );

  List<String> titles(List<StoredBook> books, LibrarySort sort) => [
    for (final book in inOrder(books, sort)) book.title,
  ];

  test('keeps the newest first', () {
    expect(titles([book('b'), book('a')], LibrarySort.newest), ['b', 'a']);
  });

  test('sorts titles without their article, case, and accents', () {
    expect(
      titles([
        book('zoo'),
        book('The Bell'),
        book('Éclair'),
        book('A Cat'),
        book('An Ant'),
        // Nothing would be left of these.
        book('The'),
        book('***'),
      ], LibrarySort.title),
      ['An Ant', 'The Bell', 'A Cat', 'Éclair', 'The', 'zoo', '***'],
    );
  });

  test('sorts authors by the end of their name, and their books by series', () {
    expect(
      titles([
        book('no author'),
        book('alone', author: 'Brandon Sanderson'),
        book('m10', author: 'Brandon Sanderson', series: 'Mist', number: 10),
        book('m2.5', author: 'Brandon Sanderson', series: 'Mist', number: 2.5),
        book('m?', author: 'Brandon Sanderson', series: 'Mist'),
        book('m2', author: 'Brandon Sanderson', series: 'The Mist', number: 2),
        book('e', author: 'Brandon Sanderson', series: 'Elan', number: 1),
        book('king', author: 'Martin Luther King, Jr.'),
        book('other', author: 'Aaron Sanderson'),
      ], LibrarySort.author),
      ['king', 'other', 'e', 'm2', 'm2.5', 'm10', 'm?', 'alone', 'no author'],
    );
  });

  test('keeps a series together if its author is written differently', () {
    expect(
      titles([
        book('3', author: 'J.R.R. Tolkien', series: 'Rings', number: 3),
        book('2', author: 'J. R. R. Tolkien', series: 'Rings', number: 2),
        book('1', author: 'J.R.R. Tolkien', series: 'Rings', number: 1),
        book('other', author: 'John Tolkien'),
      ], LibrarySort.author),
      ['other', '1', '2', '3'],
    );
  });

  test('has what was played last first, and then the newest', () {
    expect(
      titles([
        book('new'),
        book('before', playedAt: 1),
        book('old'),
        // That isn't listening.
        book('marked', markedAt: 3),
        book('marked elsewhere', playedAt: 4, track: 0),
        book('last', playedAt: 2),
      ], LibrarySort.recentlyPlayed),
      ['last', 'before', 'new', 'old', 'marked', 'marked elsewhere'],
    );
  });
}
