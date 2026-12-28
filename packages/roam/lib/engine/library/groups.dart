import 'package:collection/collection.dart';
import 'package:roam/engine/database/database.dart';
import 'package:roam/model/group_names.dart';
import 'package:roam/model/group_view.dart';

/// The books of [group] in the library.
///
/// [names] are those of the genres or publishers by ISBN, for a group of these. For a
/// series, what Hardcover says in addition to Libro.fm.
List<StoredBook> booksOf(
  GroupId group,
  List<StoredBook> library, {
  Map<String, List<String>> names = const {},
}) {
  final key = groupKey(group.kind, group.name);
  return [
    for (final book in library)
      if (_namesOf(
        group.kind,
        book,
        names,
      ).any((name) => groupKey(group.kind, name) == key))
        book,
  ];
}

/// Shows [books], which are those of [group]. These are only the ones in the library, so
/// nothing here says whether a series is complete.
GroupView groupView(GroupId group, List<StoredBook> books) {
  switch (group.kind) {
    case GroupKind.author:
      return _bySeries(books);
    case GroupKind.series:
      return GroupView([_series(books)]);
    case GroupKind.narrator || GroupKind.genre || GroupKind.publisher:
      return GroupView([if (books.isNotEmpty) _others(books)]);
  }
}

GroupView _bySeries(List<StoredBook> books) {
  final bySeries = <String, List<StoredBook>>{};
  final others = <StoredBook>[];
  for (final book in books) {
    if (book.series case final series?) {
      (bySeries[groupKey(GroupKind.series, series)] ??= []).add(book);
    } else {
      others.add(book);
    }
  }
  return GroupView([
    for (final MapEntry(value: books) in bySeries.entries.sortedBy(
      (entry) => entry.key,
    ))
      _series(books, name: books.first.series),
    if (others.isNotEmpty) _others(others),
  ]);
}

List<String> _namesOf(
  GroupKind kind,
  StoredBook book,
  Map<String, List<String>> names,
) => switch (kind) {
  GroupKind.author => book.authors,
  GroupKind.narrator => book.narrators,
  GroupKind.series => [?book.series, ...?names[book.isbn]],
  GroupKind.genre || GroupKind.publisher => names[book.isbn] ?? const [],
};

/// In the order of the library.
GroupSection _others(List<StoredBook> books) =>
    GroupSection([for (final book in books) GroupEntry(book.isbn)]);

/// In the order of their numbers. The ones without are at the end, as in the library.
GroupSection _series(List<StoredBook> books, {String? name}) {
  final sorted = [...books];
  mergeSort(
    sorted,
    compare: (a, b) => switch ((a.seriesNumber, b.seriesNumber)) {
      (final a?, final b?) => a.compareTo(b),
      (null, null) => 0,
      (null, _) => 1,
      (_, null) => -1,
    },
  );
  return GroupSection([
    for (final book in sorted)
      GroupEntry(
        book.isbn,
        number: switch (book.seriesNumber) {
          final number? => 'Book ${formatNumber(number)}',
          null => null,
        },
      ),
  ], series: name);
}
