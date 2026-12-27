import 'package:collection/collection.dart';
import 'package:libroam/engine/database/database.dart';
import 'package:libroam/model/fold.dart';
import 'package:libroam/model/group_view.dart';

/// Identifies an author or a series. Libro.fm has only names, which can be written in
/// several ways, such as `J.R.R. Tolkien` and `J. R. R. Tolkien`.
String groupKey(GroupKind kind, String name) {
  var words = fold(name);
  if (kind == GroupKind.series) {
    final short = words
        .replaceFirst(RegExp('^the '), '')
        .replaceFirst(RegExp(r' series$'), '');
    if (short.isNotEmpty) words = short;
  }
  final key = words.replaceAll(' ', '');
  // Such as a name that is only punctuation.
  return key.isEmpty ? name.trim().toLowerCase() : key;
}

/// Finds the books of [group] in the library. Only those that the listener has, so
/// nothing here says whether a series is complete.
GroupView groupView(GroupId group, List<StoredBook> library) {
  final key = groupKey(group.kind, group.name);
  final books = [
    for (final book in library)
      if (_namesOf(group.kind, book).any((n) => groupKey(group.kind, n) == key))
        book,
  ];
  if (group.kind == GroupKind.series) return GroupView([_series(books)]);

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
    if (others.isNotEmpty)
      GroupSection([for (final book in others) GroupEntry(book.isbn)]),
  ]);
}

List<String> _namesOf(GroupKind kind, StoredBook book) => switch (kind) {
  GroupKind.author => book.authors,
  GroupKind.series => [?book.series],
};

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

/// The database has every number as a real one.
String formatNumber(num number) =>
    number == number.roundToDouble() ? '${number.round()}' : '$number';
