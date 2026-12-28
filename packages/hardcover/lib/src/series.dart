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

  /// Null if the book is missing.
  static SeriesEntry? fromJson(Json json) {
    final book = json.optionalObject('book');
    if (book == null) return null;
    return SeriesEntry(
      book: HardcoverBook.fromJson(book),
      position: json.optionalDouble('position'),
      label: json.optionalString('details'),
      isCompilation: json['compilation'] == true,
    );
  }

  final HardcoverBook book;

  /// Such as 1.5 for a novella between two books. For a compilation, the one of its
  /// first book.
  final double? position;

  /// [position] as text, or such as `1-3` for a compilation.
  final String? label;
  final bool isCompilation;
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
}
