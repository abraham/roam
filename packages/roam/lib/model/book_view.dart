import 'package:roam/model/chapter_view.dart';
import 'package:roam/model/download_state.dart';
import 'package:roam/model/store_link.dart';

/// A book as it is shown in the library, with its text ready to draw.
final class BookView {
  const BookView({
    required this.isbn,
    required this.title,
    required this.authors,
    this.authorNames = const [],
    this.searchText = '',
    this.coverUrl,
    this.color,
    this.progress,
    this.ownSpeed,
    this.isArchived = false,
    this.download = const NotDownloaded(),
  });

  final String isbn;
  final String title;

  /// The names of all authors, or empty if they are unknown.
  final String authors;

  /// The same one by one, for the links to their pages.
  final List<String> authorNames;

  /// Everything to find the book by, after `fold`.
  final String searchText;

  /// What to ask the engine for, to get the file of the cover.
  final String? coverUrl;

  /// A dark color from the cover, as ARGB. Light text is readable on it. Null
  /// until the cover was downloaded once.
  final int? color;

  /// Null if the listener hasn't started the book.
  final BookProgress? progress;

  /// In percent. Null if the book has the speed from the settings.
  final int? ownSpeed;

  /// Whether the listener put it away, so only looking for it finds it.
  final bool isArchived;
  final DownloadState download;

  /// Its address on Libro.fm.
  String get page => storePageOf(isbn);

  Reading get reading => switch (progress) {
    null => Reading.notStarted,
    BookProgress(isFinished: true) => Reading.finished,
    _ => Reading.inProgress,
  };

  /// The names are in [authors] too.
  Object get _values => (
    isbn,
    title,
    authors,
    searchText,
    coverUrl,
    color,
    progress,
    ownSpeed,
    isArchived,
    download,
  );

  @override
  bool operator ==(Object other) =>
      other is BookView && _values == other._values;

  @override
  int get hashCode => _values.hashCode;
}

enum Reading { notStarted, inProgress, finished }

/// How far the listener is in a book.
final class BookProgress {
  const BookProgress({
    required this.text,
    this.percent,
    this.isFinished = false,
  });

  /// Null if that isn't known, such as for a book that was started in Libro.fm's
  /// own app and isn't downloaded.
  final int? percent;

  /// Such as `3 h 12 min left`.
  final String text;
  final bool isFinished;

  Object get _values => (percent, text, isFinished);

  @override
  bool operator ==(Object other) =>
      other is BookProgress && _values == other._values;

  @override
  int get hashCode => _values.hashCode;
}

/// What the page of a book shows in addition to its [BookView]. Everything that
/// isn't known is null or empty.
final class BookDetails {
  const BookDetails({
    required this.isbn,
    this.subtitle,
    this.narrators = const [],
    this.genres = const [],
    this.series,
    this.seriesName,
    this.length,
    this.publisher,
    this.year,
    this.description,
    this.chapters = const [],
  });

  final String isbn;
  final String? subtitle;
  final List<String> narrators;
  final List<String> genres;

  /// Such as `Mistborn, book 1`.
  final String? series;

  /// The same without the number, for the link to its page.
  final String? seriesName;

  /// Of the audio, whatever the speed is.
  final Duration? length;

  final String? publisher;

  /// When it was published.
  final int? year;

  /// Without markup. Paragraphs are separated by empty lines.
  final String? description;

  /// Empty until the book is downloaded.
  final List<ChapterView> chapters;
}
