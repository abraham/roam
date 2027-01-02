part of 'database.dart';

/// What the listener would like to have.
extension WishlistTable on AppDatabase {
  /// Without what they have by now, which Libro.fm can take a while to leave out.
  List<StoredWish> readWishlist() => [
    for (final row in _db.select(
      'SELECT isbn, title, authors, cover_url FROM wishlist '
      'WHERE isbn NOT IN (SELECT isbn FROM books WHERE is_owned = 1) '
      'ORDER BY place',
    ))
      (
        isbn: row['isbn'] as String,
        title: row['title'] as String,
        authors: [
          ...(jsonDecode(row['authors'] as String) as List<Object?>)
              .cast<String>(),
        ],
        coverUrl: row['cover_url'] as String?,
      ),
  ];

  /// [books] has to be all of it.
  void writeWishlist(List<Book> books) => _transaction(() {
    _db.execute('DELETE FROM wishlist');
    for (final (place, book) in books.indexed) {
      final cover = book.coverUrl;
      _db.execute('INSERT INTO wishlist VALUES (?, ?, ?, ?, ?)', [
        book.isbn,
        place,
        book.title,
        jsonEncode(book.authors),
        cover != null && cover.isScheme('https') ? '$cover' : null,
      ]);
    }
  });
}
