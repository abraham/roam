import 'package:collection/collection.dart';
import 'package:libroam/engine/database/database.dart';
import 'package:libroam/engine/library/groups.dart';
import 'package:libroam/model/fold.dart';
import 'package:libroam/model/group_view.dart';
import 'package:libroam/model/settings.dart';

/// Puts books in the order that the listener chose. They have to be in the order of the
/// database, which has the newest first. Books that are otherwise the same stay in it.
List<StoredBook> inOrder(List<StoredBook> books, LibrarySort sort) =>
    switch (sort) {
      LibrarySort.newest => books,
      LibrarySort.title => _by(books, (book) => [_titleKey(book.title)]),
      LibrarySort.author => _by(
        books,
        (book) => [
          _authorKey(book.authors.firstOrNull),
          switch (book.series) {
            final series? => groupKey(GroupKind.series, series),
            // After the series.
            null => _last,
          },
          // As wide as each other, since they are compared as text.
          switch (book.seriesNumber) {
            final number? => (number * 100).round().toString().padLeft(9, '0'),
            null => _last,
          },
          _titleKey(book.title),
        ],
      ),
      LibrarySort.recentlyPlayed => [
        ...books
            .where(_isPlayed)
            .sorted(
              (a, b) =>
                  b.progress!.listenedAt.compareTo(a.progress!.listenedAt),
            ),
        ...books.whereNot(_isPlayed),
      ],
    };

/// A book can also have progress because it was only marked as finished or archived. If
/// that was on another device, it is at the start.
bool _isPlayed(StoredBook book) => switch (book.progress) {
  final progress? =>
    progress.movedAt != null &&
        progress.position != (track: 0, offset: Duration.zero),
  null => false,
};

/// After every other text.
const _last = '\u{10ffff}';

/// Works out each key once, since that takes longer than comparing them.
List<StoredBook> _by(
  List<StoredBook> books,
  List<String> Function(StoredBook) keyOf,
) {
  final keyed = [for (final book in books) (book: book, key: keyOf(book))];
  mergeSort(
    keyed,
    compare: (a, b) {
      for (final (index, part) in a.key.indexed) {
        final order = part.compareTo(b.key[index]);
        if (order != 0) return order;
      }
      return 0;
    },
  );
  return [for (final (:book, key: _) in keyed) book];
}

/// Without an article at the start, as in a bookshop.
String _titleKey(String title) {
  final words = fold(title);
  final short = words.replaceFirst(RegExp('^(the|a|an) '), '');
  return short.isEmpty ? _last : short;
}

const _suffixes = {'jr', 'sr', 'ii', 'iii', 'iv', 'phd', 'md'};

/// By the last word of the name, which is a guess: Libro.fm doesn't say which part of it
/// is the family name.
String _authorKey(String? name) {
  final words = fold(name ?? '').split(' ');
  while (words.length > 1 && _suffixes.contains(words.last)) {
    words.removeLast();
  }
  // Without spaces, since initials are written with and without them.
  return words.last.isEmpty ? _last : '${words.last} ${words.join()}';
}
