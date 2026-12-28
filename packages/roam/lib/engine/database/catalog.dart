part of 'database.dart';

/// What Hardcover knows about the books in the library. All of it can be asked for
/// again.
extension CatalogTables on AppDatabase {
  /// By ISBN.
  Map<String, StoredMatch> readMatches() => {
    for (final row in _db.select(
      'SELECT isbn, book_id, checked_at FROM catalog_matches',
    ))
      row['isbn'] as String: (
        bookId: row['book_id'] as int?,
        checkedAt: _date(row['checked_at'])!,
      ),
  };

  /// The series that a book belongs to there, the most important one first.
  List<StoredPlace> readPlaces(String isbn) => [
    for (final row in _db.select(
      'SELECT series_id, name, position FROM catalog_places '
      'JOIN catalog_matches USING (book_id) WHERE isbn = ? ORDER BY place',
      [isbn],
    ))
      (
        seriesId: row['series_id'] as int,
        name: row['name'] as String,
        position: (row['position'] as num?)?.toDouble(),
      ),
  ];

  /// Remembers which book each ISBN is, or null for none. Leaves out books that are gone,
  /// such as after removing the account.
  void writeMatches(Map<String, HardcoverBook?> matches, DateTime time) =>
      _transaction(() {
        for (final MapEntry(key: isbn, value: book) in matches.entries) {
          _db.execute(
            'INSERT OR REPLACE INTO catalog_matches '
            'SELECT isbn, ?2, ?3 FROM books WHERE isbn = ?1',
            [isbn, book?.id, time.millisecondsSinceEpoch],
          );
          if (book == null) continue;
          _db.execute('DELETE FROM catalog_places WHERE book_id = ?', [
            book.id,
          ]);
          for (final (place, series) in book.series.indexed) {
            _db.execute('INSERT INTO catalog_places VALUES (?, ?, ?, ?, ?)', [
              book.id,
              place,
              series.seriesId,
              series.name,
              series.position,
            ]);
          }
        }
      });

  void deleteCatalog() => _transaction(_deleteCatalog);

  void _deleteCatalog() {
    for (final table in const ['catalog_matches', 'catalog_places']) {
      _db.execute('DELETE FROM $table');
    }
  }
}
