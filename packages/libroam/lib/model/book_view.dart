import 'package:libroam/model/download_state.dart';

/// A book as it is shown in the library, with its text ready to draw.
final class BookView {
  const BookView({
    required this.isbn,
    required this.title,
    required this.authors,
    this.download = const NotDownloaded(),
  });

  final String isbn;
  final String title;

  /// The names of all authors, or empty if they are unknown.
  final String authors;
  final DownloadState download;

  Object get _values => (isbn, title, authors, download);

  @override
  bool operator ==(Object other) =>
      other is BookView && _values == other._values;

  @override
  int get hashCode => _values.hashCode;
}
