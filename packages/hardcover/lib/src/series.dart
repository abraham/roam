import 'package:collection/collection.dart';

import 'book.dart';
import 'json.dart';

/// A book in a series.
final class SeriesEntry {
  const SeriesEntry({
    required this.book,
    this.position,
    this.label,
    this.isCompilation = false,
  });

  final HardcoverBook book;

  /// Such as 1.5 for a novella between two books. For a compilation, the one of its
  /// first book.
  final double? position;

  /// [position] as text, such as `1` or `1.5`, or such as `1-3` for a compilation.
  final String? label;
  final bool isCompilation;

  /// Whether it is one of the main books of the series, and not something in between.
  bool get isMain => !isCompilation && isMainPosition(position);

  Object get _values => (book, position, label, isCompilation);

  @override
  bool operator ==(Object other) =>
      other is SeriesEntry && _values == other._values;

  @override
  int get hashCode => _values.hashCode;

  @override
  String toString() => 'SeriesEntry(${label ?? position}, $book)';
}

/// A series with all of its books.
final class HardcoverSeries {
  const HardcoverSeries({
    required this.id,
    required this.name,
    this.author,
    this.isCompleted,
    this.mainBookCount,
    this.books = const [],
    this.compilations = const [],
  });

  final int id;

  /// Empty if Hardcover doesn't know it.
  final String name;

  /// The main one.
  final HardcoverAuthor? author;

  /// Null if nobody said.
  final bool? isCompleted;

  /// How many books it has without companions.
  final int? mainBookCount;

  /// In order, and one for each position. Those without a position are at the end.
  final List<SeriesEntry> books;

  /// Books that have several of the series in them, in order.
  final List<SeriesEntry> compilations;

  /// Its page on Hardcover, also after its name changes.
  Uri get page => Uri.parse('https://hardcover.app/id/series/$id');

  Object get _values => (id, name, author, isCompleted, mainBookCount);

  @override
  bool operator ==(Object other) =>
      other is HardcoverSeries &&
      _values == other._values &&
      const ListEquality<SeriesEntry>().equals(books, other.books) &&
      const ListEquality<SeriesEntry>().equals(
        compilations,
        other.compilations,
      );

  @override
  int get hashCode => _values.hashCode;

  @override
  String toString() => 'HardcoverSeries($id, $name, ${books.length} books)';
}

/// Null if the book is missing.
SeriesEntry? parseSeriesEntry(Json json) {
  final book = json.optionalObject('book');
  if (book == null) return null;
  return SeriesEntry(
    book: parseBook(book),
    position: json.optionalDouble('position'),
    label: readLabel(json),
    isCompilation: json['compilation'] == true,
  );
}
