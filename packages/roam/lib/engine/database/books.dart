part of 'database.dart';

/// What Libro.fm says about the books, and when it was asked.
extension BookTables on AppDatabase {
  /// The books in the library, and downloaded ones that were removed from it.
  List<StoredBook> readBooks() {
    final authors = _allNames('book_authors');
    final narrators = _allNames('book_narrators');
    return [
      for (final row in _db.select(
        "$_shownBooks WHERE is_owned = 1 OR status = 'done' "
        'ORDER BY is_owned DESC, place',
      ))
        _book(
          row,
          authors[row['isbn']] ?? const [],
          narrators[row['isbn']] ?? const [],
        ),
    ];
  }

  /// By ISBN.
  Map<String, List<String>> readGenres() => _allNames('book_genres');

  /// By ISBN, each with one name.
  Map<String, List<String>> readPublishers() => {
    for (final row in _db.select(
      'SELECT isbn, publisher FROM books WHERE publisher IS NOT NULL',
    ))
      row['isbn'] as String: [row['publisher'] as String],
  };

  /// By ISBN.
  Map<String, List<String>> _allNames(String table) {
    final names = <String, List<String>>{};
    for (final row in _db.select(
      'SELECT isbn, name FROM $table ORDER BY isbn, place',
    )) {
      (names[row['isbn'] as String] ??= []).add(row['name'] as String);
    }
    return names;
  }

  StoredBook? readBook(String isbn) {
    final rows = _db.select('$_shownBooks WHERE isbn = ?', [isbn]);
    if (rows.isEmpty) return null;
    return _book(
      rows.single,
      _names('book_authors', isbn),
      _names('book_narrators', isbn),
    );
  }

  List<String> _names(String table, String isbn) => [
    for (final row in _db.select(
      'SELECT name FROM $table WHERE isbn = ? ORDER BY place',
      [isbn],
    ))
      row['name'] as String,
  ];

  StoredDetails? readDetails(String isbn) {
    final rows = _db.select(
      'SELECT subtitle, series, series_number, duration_ms, publisher, '
      'published_at, description FROM books WHERE isbn = ?',
      [isbn],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    return StoredDetails(
      subtitle: row['subtitle'] as String?,
      narrators: _names('book_narrators', isbn),
      genres: _names('book_genres', isbn),
      series: row['series'] as String?,
      seriesNumber: row['series_number'] as num?,
      duration: _duration(row['duration_ms']),
      publisher: row['publisher'] as String?,
      publishedAt: _date(row['published_at']),
      description: row['description'] as String?,
    );
  }

  /// Replaces what is known about the library. [books] has to be all of it.
  ///
  /// Books that are missing are only marked, so their downloads and positions
  /// stay.
  void writeLibrary(List<Book> books, DateTime time) => _transaction(() {
    _db.execute('UPDATE books SET is_owned = 0');
    final insertBook = _db.prepare('''
      INSERT INTO books (
        isbn, title, place, is_owned, subtitle, series, series_number,
        description, publisher, published_at, duration_ms, cover_url, is_hidden,
        hidden_at
      )
      VALUES (?1, ?2, ?3, 1, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)
      ON CONFLICT DO UPDATE SET
        title = ?2, place = ?3, is_owned = 1, subtitle = ?4, series = ?5,
        series_number = ?6, description = ?7, publisher = ?8, published_at = ?9,
        duration_ms = ?10, cover_url = ?11,
        is_hidden = iif($_isHiddenNew, ?12, is_hidden),
        hidden_at = iif($_isHiddenNew, ?13, hidden_at)
    ''');
    final insertAuthor = _db.prepare(
      'INSERT INTO book_authors VALUES (?, ?, ?)',
    );
    final insertNarrator = _db.prepare(
      'INSERT INTO book_narrators VALUES (?, ?, ?)',
    );
    final insertGenre = _db.prepare('INSERT INTO book_genres VALUES (?, ?, ?)');
    try {
      for (final (place, book) in books.indexed) {
        final cover = book.coverUrl;
        insertBook.execute([
          book.isbn,
          book.title,
          place,
          book.subtitle,
          book.series,
          book.seriesNumber?.toDouble(),
          book.description,
          book.publisher,
          book.publicationDate?.millisecondsSinceEpoch,
          book.duration?.inMilliseconds,
          cover != null && cover.isScheme('https') ? '$cover' : null,
          _int(book.state?.isArchived),
          book.state?.changedAt?.millisecondsSinceEpoch,
        ]);
      }
      // The others keep their names, since they can still be downloaded.
      for (final table in const [
        'book_authors',
        'book_narrators',
        'book_genres',
      ]) {
        _db.execute(
          'DELETE FROM $table '
          'WHERE isbn IN (SELECT isbn FROM books WHERE is_owned = 1)',
        );
      }
      for (final book in books) {
        for (final (place, name) in book.authors.indexed) {
          insertAuthor.execute([book.isbn, place, name]);
        }
        for (final (place, name) in book.narrators.indexed) {
          insertNarrator.execute([book.isbn, place, name]);
        }
        for (final (place, name) in book.genres.indexed) {
          insertGenre.execute([book.isbn, place, name]);
        }
      }
    } finally {
      insertBook.close();
      insertAuthor.close();
      insertNarrator.close();
      insertGenre.close();
    }
    _db.execute('INSERT OR REPLACE INTO refreshes VALUES (1, ?, NULL, NULL)', [
      time.millisecondsSinceEpoch,
    ]);
  });

  StoredRefresh readRefresh() {
    final row = _db
        .select('SELECT updated_at, failed_at, problem FROM refreshes')
        .firstOrNull;
    return (
      updatedAt: _date(row?['updated_at']),
      failedAt: _date(row?['failed_at']),
      problem: switch (row?['problem']) {
        final String problem => LoadProblem.values.byName(problem),
        _ => null,
      },
    );
  }

  void writeFailedRefresh(LoadProblem problem, DateTime time) => _db.execute(
    '''
    INSERT INTO refreshes VALUES (1, NULL, ?1, ?2)
    ON CONFLICT DO UPDATE SET failed_at = ?1, problem = ?2
    ''',
    [time.millisecondsSinceEpoch, problem.name],
  );
}

const _shownBooks =
    '''
  SELECT isbn, title, subtitle, series, series_number, cover_url, color, books.duration_ms AS book_ms,
    status, problem, validator, file, books.speed IS NOT NULL AS has_speed,
    coalesce(books.speed, (SELECT speed FROM settings), 100) AS speed,
    coalesce(wants_hidden, is_hidden, 0) AS is_archived,
    $_progressColumns
  FROM books
  LEFT JOIN covers ON covers.url = cover_url
  LEFT JOIN downloads USING (isbn)
  LEFT JOIN positions USING (isbn)
''';

StoredBook _book(Row row, List<String> authors, List<String> narrators) =>
    StoredBook(
      isbn: row['isbn'] as String,
      title: row['title'] as String,
      subtitle: row['subtitle'] as String?,
      authors: authors,
      narrators: narrators,
      series: row['series'] as String?,
      seriesNumber: row['series_number'] as num?,
      coverUrl: row['cover_url'] as String?,
      color: row['color'] as int?,
      duration: _duration(row['book_ms']),
      download: switch (row['status']) {
        final String status => (
          status: DownloadStatus.values.byName(status),
          problem: switch (row['problem']) {
            final String problem => DownloadProblem.values.byName(problem),
            _ => null,
          },
          validator: row['validator'] as String?,
          file: row['file'] as String?,
        ),
        _ => null,
      },
      progress: row['track'] == null ? null : _progress(row),
      speed: row['speed'] as int,
      hasOwnSpeed: row['has_speed'] == 1,
      isArchived: row['is_archived'] == 1,
    );

/// Whether an answer of Libro.fm from the time ?13 isn't older than what it was told.
const _isHiddenNew = 'hidden_at IS NULL OR ?13 >= hidden_at';
