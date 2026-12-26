/// A book as it is shown in the library, with its text ready to draw.
final class BookView {
  const BookView({
    required this.isbn,
    required this.title,
    required this.authors,
  });

  final String isbn;
  final String title;

  /// The names of all authors, or empty if they are unknown.
  final String authors;
}
