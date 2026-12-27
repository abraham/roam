part of 'database.dart';

/// The colors of covers. Their files are not here.
extension CoverTables on AppDatabase {
  bool hasColor(String coverUrl) =>
      _db.select('SELECT 1 FROM covers WHERE url = ?', [coverUrl]).isNotEmpty;

  void writeColor(String coverUrl, int color) => _db.execute(
    'INSERT OR REPLACE INTO covers VALUES (?, ?)',
    [coverUrl, color],
  );

  /// The books that have a cover.
  List<String> readIsbnsOf(String coverUrl) => [
    for (final row in _db.select('SELECT isbn FROM books WHERE cover_url = ?', [
      coverUrl,
    ]))
      row['isbn'] as String,
  ];

  /// Whether a cover belongs to a downloaded book.
  bool isDownloadedCover(String coverUrl) => _db.select(
    'SELECT 1 FROM books JOIN downloads USING (isbn) '
    "WHERE cover_url = ? AND status = 'done'",
    [coverUrl],
  ).isNotEmpty;
}
