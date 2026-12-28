part of 'database.dart';

/// What Hardcover knows about the books in the library. All of it can be asked for
/// again, except for what the listener chose.
extension CatalogTables on AppDatabase {
  /// By ISBN.
  Map<String, StoredMatch> readMatches() => {
    for (final row in _db.select(
      'SELECT isbn, book_id, checked_at, '
      'isbn IN (SELECT isbn FROM catalog_choices) AS is_chosen '
      'FROM catalog_matches',
    ))
      row['isbn'] as String: (
        bookId: row['book_id'] as int?,
        checkedAt: _date(row['checked_at'])!,
        isChosen: row['is_chosen'] == 1,
      ),
  };

  /// Which book the listener said that one is, by ISBN. Null for none of Hardcover's.
  Map<String, int?> readChoices() => {
    for (final row in _db.select('SELECT isbn, book_id FROM catalog_choices'))
      row['isbn'] as String: row['book_id'] as int?,
  };

  /// Also makes that the match, with what is known about the book from its series. The
  /// rest has to be looked up.
  void writeChoice(String isbn, int? bookId, DateTime time) => _transaction(() {
    _db
      ..execute(
        'INSERT OR REPLACE INTO catalog_choices '
        'SELECT isbn, ?2 FROM books WHERE isbn = ?1',
        [isbn, bookId],
      )
      ..execute(
        'INSERT OR REPLACE INTO catalog_matches '
        'SELECT isbn, ?2, ?3 FROM books WHERE isbn = ?1',
        [isbn, bookId, if (bookId == null) time.millisecondsSinceEpoch else 0],
      )
      ..execute(
        '''
        INSERT INTO catalog_places
        SELECT book_id, row_number() OVER (ORDER BY series_id, place) - 1,
          series_id, name, position, is_compilation
        FROM catalog_series_books JOIN catalog_series ON id = series_id
        WHERE book_id = ?1
          AND NOT EXISTS (SELECT 1 FROM catalog_places WHERE book_id = ?1)
        ''',
        [bookId],
      );
  });

  /// The book has to be found again after this.
  void deleteChoice(String isbn) => _transaction(() {
    for (final table in const ['catalog_choices', 'catalog_matches']) {
      _db.execute('DELETE FROM $table WHERE isbn = ?', [isbn]);
    }
  });

  /// The series that each book belongs to there, by ISBN. The most important one is first.
  Map<String, List<StoredPlace>> readPlaces() {
    final places = <String, List<StoredPlace>>{};
    for (final row in _db.select(
      'SELECT isbn, series_id, name, position, is_compilation '
      'FROM catalog_places JOIN catalog_matches USING (book_id) ORDER BY place',
    )) {
      (places[row['isbn'] as String] ??= []).add((
        seriesId: row['series_id'] as int,
        name: row['name'] as String,
        position: row['position'] as double?,
        isCompilation: row['is_compilation'] == 1,
      ));
    }
    return places;
  }

  /// Remembers which book each ISBN is, or null for none. Leaves out books that are gone,
  /// such as after removing the account, and those that the listener said are another one.
  void writeMatches(
    Map<String, HardcoverBook?> matches,
    DateTime time,
  ) => _transaction(() {
    for (final MapEntry(key: isbn, value: book) in matches.entries) {
      _db.execute(
        'INSERT OR REPLACE INTO catalog_matches '
        'SELECT isbn, ?2, ?3 FROM books WHERE isbn = ?1 AND NOT EXISTS ('
        'SELECT 1 FROM catalog_choices WHERE isbn = ?1 AND book_id IS NOT ?2)',
        [isbn, book?.id, time.millisecondsSinceEpoch],
      );
      if (book == null) continue;
      _db.execute('DELETE FROM catalog_places WHERE book_id = ?', [book.id]);
      for (final (place, series) in book.series.indexed) {
        _db.execute('INSERT INTO catalog_places VALUES (?, ?, ?, ?, ?, ?)', [
          book.id,
          place,
          series.seriesId,
          series.name,
          series.position,
          _int(series.isCompilation),
        ]);
      }
    }
  });

  /// Null if it was never asked for.
  StoredSeries? readSeries(int id) {
    final row = _db.select(
      'SELECT name, checked_at FROM catalog_series WHERE id = ?',
      [id],
    ).firstOrNull;
    if (row == null) return null;
    final entries = [
      for (final row in _db.select(
        'SELECT * FROM catalog_series_books WHERE series_id = ? ORDER BY place',
        [id],
      ))
        _seriesEntry(row),
    ];
    return (
      checkedAt: _date(row['checked_at'])!,
      series: switch (row['name']) {
        final String name => HardcoverSeries(
          id: id,
          name: name,
          books: [...entries.where((entry) => !entry.isCompilation)],
          compilations: [...entries.where((entry) => entry.isCompilation)],
        ),
        _ => null,
      },
    );
  }

  /// Remembers what Hardcover says about the series [id], also if that is that there is
  /// none. It can have another ID there by now.
  void writeSeries(int id, HardcoverSeries? series, DateTime time) =>
      _transaction(() {
        _db
          ..execute('DELETE FROM catalog_series_books WHERE series_id = ?', [
            id,
          ])
          ..execute('INSERT OR REPLACE INTO catalog_series VALUES (?, ?, ?)', [
            id,
            series?.name,
            time.millisecondsSinceEpoch,
          ]);
        if (series == null) return;
        for (final (place, entry) in [
          ...series.books,
          ...series.compilations,
        ].indexed) {
          final book = entry.book;
          _db.execute(
            'INSERT INTO catalog_series_books '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [
              id,
              place,
              book.id,
              entry.position,
              entry.label,
              _int(entry.isCompilation),
              book.title,
              book.subtitle,
              jsonEncode([
                for (final author in book.authors)
                  {'id': author.id, 'name': author.name},
              ]),
              // The ones of books aren't square.
              (book.audioCoverUrl ?? book.coverUrl)?.toString(),
              book.releaseDate?.millisecondsSinceEpoch,
              book.releaseYear,
              book.readerCount,
              jsonEncode(book.audioIsbns),
            ],
          );
        }
      });

  /// A book of Hardcover in any of the series that were opened.
  HardcoverBook? readSeriesBook(int bookId) => _db
      .select('SELECT * FROM catalog_series_books WHERE book_id = ? LIMIT 1', [
        bookId,
      ])
      .map(_seriesEntry)
      .firstOrNull
      ?.book;

  static SeriesEntry _seriesEntry(Row row) => SeriesEntry(
    position: row['position'] as double?,
    label: row['label'] as String?,
    isCompilation: row['is_compilation'] == 1,
    book: HardcoverBook(
      id: row['book_id'] as int,
      title: row['title'] as String,
      subtitle: row['subtitle'] as String?,
      authors: [
        for (final author in (jsonDecode(
          row['authors'] as String,
        ) as List<Object?>).cast<Map<String, Object?>>())
          HardcoverAuthor.fromJson(author),
      ],
      coverUrl: switch (row['cover_url']) {
        final String url => Uri.parse(url),
        _ => null,
      },
      releaseDate: _date(row['released_at']),
      releaseYear: row['release_year'] as int?,
      readerCount: row['readers'] as int,
      audioIsbns: [
        ...(jsonDecode(row['isbns'] as String) as List<Object?>).cast<String>(),
      ],
    ),
  );

  /// What the listener chose stays, for when they connect an account again.
  void deleteCatalog() => _transaction(_deleteCatalog);

  void _deleteCatalog() {
    for (final table in const [
      'catalog_matches',
      'catalog_places',
      'catalog_series_books',
      'catalog_series',
    ]) {
      _db.execute('DELETE FROM $table');
    }
  }
}
