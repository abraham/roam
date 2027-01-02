/// The address of an audiobook on Libro.fm.
String storePageOf(String isbn) =>
    '${Uri.https('libro.fm', '/audiobooks/$isbn')}';

/// Where to get a book that the listener doesn't have.
final class StoreLink {
  const StoreLink(this.page, {this.isPreorder = false, this.otherTitle});

  /// Its address on Libro.fm.
  final String page;

  /// Whether it isn't out yet.
  final bool isPreorder;

  /// What it is called there, if that is something else, such as in another language.
  final String? otherTitle;
}
