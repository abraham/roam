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

  /// Also makes that the match. What isn't known about the book has to be looked up.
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
      _writeBook(book);
    }
  });

  /// Has to be in a transaction.
  void _writeBook(HardcoverBook book) {
    _db
      ..execute(
        '''
        INSERT INTO catalog_books
          VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)
        ON CONFLICT DO UPDATE SET title = ?2, subtitle = ?3, authors = ?4,
          kind = ?5, cover_url = ?6, released_at = ?7, release_year = ?8,
          readers = ?9, isbns = ?10
        ''',
        [
          book.id,
          book.title,
          book.subtitle,
          jsonEncode([
            for (final author in book.authors)
              {'id': author.id, 'name': author.name},
          ]),
          book.kind.name,
          // The ones of books aren't square.
          (book.audioCoverUrl ?? book.coverUrl)?.toString(),
          book.releaseDate?.millisecondsSinceEpoch,
          book.releaseYear,
          book.readerCount,
          jsonEncode(book.audioIsbns),
        ],
      )
      ..execute('DELETE FROM catalog_places WHERE book_id = ?', [book.id]);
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

  /// Who wrote each book in the library, by ISBN.
  Map<String, List<HardcoverAuthor>> readCatalogAuthors() => {
    for (final row in _db.select(
      'SELECT isbn, authors FROM catalog_matches '
      'JOIN catalog_books ON id = book_id',
    ))
      row['isbn'] as String: _authors(row),
  };

  /// The series that any known book is in, by name. One that more books are in is first.
  List<({int id, String name})> readSeriesNames() => [
    for (final row in _db.select(
      'SELECT series_id, name FROM catalog_places GROUP BY series_id, name '
      'ORDER BY count(*) DESC, series_id',
    ))
      (id: row['series_id'] as int, name: row['name'] as String),
  ];

  /// What the collections in the library have of each series, such as `1-3`.
  Map<int, List<String>> readOwnCollections() {
    final labels = <int, List<String>>{};
    for (final row in _db.select(
      'SELECT DISTINCT series_id, label FROM catalog_series_books '
      'JOIN catalog_matches USING (book_id) '
      'WHERE is_compilation = 1 AND label IS NOT NULL',
    )) {
      (labels[row['series_id'] as int] ??= []).add(row['label'] as String);
    }
    return labels;
  }

  /// Null if it was never asked for.
  StoredSeries? readSeries(int id) {
    final row = _db.select(
      'SELECT name, checked_at FROM catalog_series WHERE id = ?',
      [id],
    ).firstOrNull;
    if (row == null) return null;
    final entries = [
      for (final row in _db.select(
        'SELECT * FROM catalog_series_books JOIN catalog_books ON id = book_id '
        'WHERE series_id = ? ORDER BY place',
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
          _writeBook(entry.book);
          _db.execute(
            'INSERT INTO catalog_series_books VALUES (?, ?, ?, ?, ?, ?)',
            [
              id,
              place,
              entry.book.id,
              entry.position,
              entry.label,
              _int(entry.isCompilation),
            ],
          );
        }
      });

  /// Null if they were never asked for.
  StoredAuthor? readAuthor(int id) {
    final row = _db.select(
      'SELECT name, checked_at FROM catalog_authors WHERE id = ?',
      [id],
    ).firstOrNull;
    if (row == null) return null;
    final series = <int, List<SeriesPlace>>{};
    for (final row in _db.select(
      'SELECT catalog_places.* FROM catalog_places '
      'JOIN catalog_author_books USING (book_id) WHERE author_id = ? '
      'ORDER BY catalog_places.place',
      [id],
    )) {
      (series[row['book_id'] as int] ??= []).add(
        SeriesPlace(
          seriesId: row['series_id'] as int,
          name: row['name'] as String,
          position: row['position'] as double?,
          isCompilation: row['is_compilation'] == 1,
        ),
      );
    }
    return (
      checkedAt: _date(row['checked_at'])!,
      found: switch (row['name']) {
        final String name => (
          author: HardcoverAuthor(id: id, name: name),
          books: [
            for (final row in _db.select(
              'SELECT catalog_books.* FROM catalog_author_books '
              'JOIN catalog_books ON id = book_id '
              'WHERE author_id = ? ORDER BY place',
              [id],
            ))
              _catalogBook(row, series: series[row['id']] ?? const []),
          ],
        ),
        _ => null,
      },
    );
  }

  /// Remembers the [books] of an author in their order, or null if there is no such author.
  void writeAuthor(
    HardcoverAuthor author,
    List<HardcoverBook>? books,
    DateTime time,
  ) => _transaction(() {
    _db
      ..execute('DELETE FROM catalog_author_books WHERE author_id = ?', [
        author.id,
      ])
      ..execute('INSERT OR REPLACE INTO catalog_authors VALUES (?, ?, ?)', [
        author.id,
        if (books == null) null else author.name,
        time.millisecondsSinceEpoch,
      ]);
    for (final (place, book) in (books ?? const <HardcoverBook>[]).indexed) {
      _writeBook(book);
      _db.execute('INSERT INTO catalog_author_books VALUES (?, ?, ?)', [
        author.id,
        place,
        book.id,
      ]);
    }
  });

  /// Any book of Hardcover that was seen, without its series.
  HardcoverBook? readCatalogBook(int id) => _db
      .select('SELECT * FROM catalog_books WHERE id = ?', [id])
      .map(_catalogBook)
      .firstOrNull;

  static SeriesEntry _seriesEntry(Row row) => SeriesEntry(
    position: row['position'] as double?,
    label: row['label'] as String?,
    isCompilation: row['is_compilation'] == 1,
    book: _catalogBook(row),
  );

  static HardcoverBook _catalogBook(
    Row row, {
    List<SeriesPlace> series = const [],
  }) => HardcoverBook(
    id: row['id'] as int,
    title: row['title'] as String,
    subtitle: row['subtitle'] as String?,
    authors: _authors(row),
    kind: BookKind.values.byName(row['kind'] as String),
    series: series,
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
  );

  static List<HardcoverAuthor> _authors(Row row) => [
    for (final author in (jsonDecode(
      row['authors'] as String,
    ) as List<Object?>).cast<Map<String, Object?>>())
      HardcoverAuthor(
        id: author['id']! as int,
        name: author['name']! as String,
      ),
  ];

  /// What the listener chose stays, for when they connect an account again.
  void deleteCatalog() => _transaction(_deleteCatalog);

  void _deleteCatalog() {
    for (final table in const [
      'catalog_matches',
      'catalog_places',
      'catalog_series_books',
      'catalog_series',
      'catalog_author_books',
      'catalog_authors',
      'catalog_books',
    ]) {
      _db.execute('DELETE FROM $table');
    }
  }
}
