import 'package:libroam/model/download_state.dart';
import 'package:libroam/model/load_problem.dart';
import 'package:librofm/librofm.dart';
import 'package:sqlite3/sqlite3.dart';

typedef StoredAccount = ({String id, String email});

/// What the library shows of a book.
typedef StoredBook = ({
  String isbn,
  String title,
  List<String> authors,
  String? coverUrl,

  /// From the cover, once it was downloaded.
  int? color,

  /// According to Libro.fm.
  Duration? duration,
  StoredDownload? download,
  StoredProgress? progress,
});

/// The rest of what is known about a book.
typedef StoredDetails = ({
  String? subtitle,
  List<String> narrators,
  String? series,
  num? seriesNumber,
  Duration? duration,
  String? publisher,
  DateTime? publishedAt,

  /// HTML.
  String? description,
});

enum DownloadStatus { queued, done, failed }

typedef StoredDownload = ({
  DownloadStatus status,

  /// Of a failed download.
  DownloadProblem? problem,

  /// Tells whether a partial file is of what the server has now.
  String? validator,

  /// The name of the finished file.
  String? file,
});

/// A position the way Libro.fm stores it: a track, counted from zero, and the
/// time since its start.
typedef StoredPosition = ({int track, Duration offset});

/// The same position as time in the whole book, which also works after its tracks
/// were removed with the download.
typedef StoredProgress = ({
  Duration time,
  Duration? duration,
  DateTime listenedAt,
});

/// How asking Libro.fm for the library went the last time.
typedef StoredRefresh = ({
  DateTime? updatedAt,
  DateTime? failedAt,
  LoadProblem? problem,
});

/// What the app knows, and the only place that has it.
///
/// Some of it exists nowhere else, so nothing here deletes it to recover from an
/// error. Never holds tokens.
final class AppDatabase {
  AppDatabase._(this._db);

  factory AppDatabase.open(String path) => _migrate(sqlite3.open(path));

  factory AppDatabase.inMemory() => _migrate(sqlite3.openInMemory());

  /// Each one leads to the next version. Only add to these, since devices have
  /// run the ones before.
  static const migrations = [
    '''
    CREATE TABLE account (
      only_one INTEGER PRIMARY KEY CHECK (only_one = 1),
      id TEXT NOT NULL,
      email TEXT NOT NULL
    ) STRICT;
    CREATE TABLE books (
      isbn TEXT PRIMARY KEY,
      title TEXT NOT NULL,
      place INTEGER NOT NULL,
      -- Whether it was in the library the last time.
      is_owned INTEGER NOT NULL
    ) STRICT;
    CREATE TABLE book_authors (
      isbn TEXT NOT NULL REFERENCES books,
      place INTEGER NOT NULL,
      name TEXT NOT NULL,
      PRIMARY KEY (isbn, place)
    ) STRICT, WITHOUT ROWID;
    CREATE TABLE downloads (
      isbn TEXT PRIMARY KEY REFERENCES books,
      status TEXT NOT NULL CHECK (status IN ('queued', 'done', 'failed')),
      queued_at INTEGER NOT NULL,
      problem TEXT,
      validator TEXT,
      file TEXT,
      CHECK (status != 'done' OR file IS NOT NULL)
    ) STRICT;
    -- Of the downloaded audio, which can have others than a later version.
    CREATE TABLE tracks (
      isbn TEXT NOT NULL REFERENCES downloads ON DELETE CASCADE,
      place INTEGER NOT NULL,
      duration_ms INTEGER NOT NULL,
      chapter_title TEXT,
      PRIMARY KEY (isbn, place)
    ) STRICT, WITHOUT ROWID;
    CREATE TABLE positions (
      isbn TEXT PRIMARY KEY REFERENCES books,
      track INTEGER NOT NULL,
      offset_ms INTEGER NOT NULL,
      listened_at INTEGER NOT NULL
    ) STRICT;
    ''',
    '''
    ALTER TABLE books ADD COLUMN subtitle TEXT;
    ALTER TABLE books ADD COLUMN series TEXT;
    ALTER TABLE books ADD COLUMN series_number REAL;
    ALTER TABLE books ADD COLUMN description TEXT;
    ALTER TABLE books ADD COLUMN publisher TEXT;
    ALTER TABLE books ADD COLUMN published_at INTEGER;
    ALTER TABLE books ADD COLUMN duration_ms INTEGER;
    ALTER TABLE books ADD COLUMN cover_url TEXT;
    CREATE TABLE book_narrators (
      isbn TEXT NOT NULL REFERENCES books,
      place INTEGER NOT NULL,
      name TEXT NOT NULL,
      PRIMARY KEY (isbn, place)
    ) STRICT, WITHOUT ROWID;
    CREATE TABLE covers (
      url TEXT PRIMARY KEY,
      color INTEGER NOT NULL
    ) STRICT, WITHOUT ROWID;
    CREATE TABLE refreshes (
      only_one INTEGER PRIMARY KEY CHECK (only_one = 1),
      updated_at INTEGER,
      failed_at INTEGER,
      problem TEXT
    ) STRICT;
    -- The position in the whole book, and how long that was.
    ALTER TABLE positions ADD COLUMN time_ms INTEGER;
    ALTER TABLE positions ADD COLUMN duration_ms INTEGER;
    UPDATE positions SET
      time_ms = offset_ms + coalesce((
        SELECT sum(t.duration_ms) FROM tracks t
        WHERE t.isbn = positions.isbn AND t.place < positions.track
      ), 0),
      duration_ms = (
        SELECT sum(t.duration_ms) FROM tracks t WHERE t.isbn = positions.isbn
      )
      WHERE isbn IN (SELECT isbn FROM tracks);
    ''',
  ];

  final Database _db;

  static AppDatabase _migrate(Database db) {
    try {
      db.execute('''
        PRAGMA busy_timeout = 5000;
        PRAGMA journal_mode = WAL;
        PRAGMA synchronous = NORMAL;
        PRAGMA foreign_keys = ON;
      ''');
      if (db.userVersion > migrations.length) {
        throw StateError('The database is from a newer version of the app');
      }
      final database = AppDatabase._(db);
      for (var v = db.userVersion; v < migrations.length; v++) {
        database._transaction(() {
          db
            ..execute(migrations[v])
            ..userVersion = v + 1;
        });
      }
      return database;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  void close() => _db.close();

  void _transaction(void Function() change) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      change();
      _db.execute('COMMIT');
    } catch (_) {
      // Some errors have already ended it.
      if (!_db.autocommit) _db.execute('ROLLBACK');
      rethrow;
    }
  }

  StoredAccount? readAccount() {
    final rows = _db.select('SELECT id, email FROM account');
    if (rows.isEmpty) return null;
    return (
      id: rows.single['id'] as String,
      email: rows.single['email'] as String,
    );
  }

  /// Only replaces the account with itself, since the books belong to it.
  void writeAccount(StoredAccount account) => _db.execute(
    '''
    INSERT INTO account VALUES (1, ?1, ?2)
    ON CONFLICT DO UPDATE SET email = ?2 WHERE id = ?1
    ''',
    [account.id, account.email],
  );

  /// Because the listener asked for it. Leaves nothing of the account.
  void deleteAccount() => _transaction(() {
    for (final table in const [
      'positions',
      'tracks',
      'downloads',
      'book_authors',
      'book_narrators',
      'books',
      'covers',
      'refreshes',
      'account',
    ]) {
      _db.execute('DELETE FROM $table');
    }
  });

  static const _shownBooks = '''
    SELECT isbn, title, cover_url, color, books.duration_ms AS book_ms,
      status, problem, validator, file,
      time_ms, positions.duration_ms AS file_ms, listened_at
    FROM books
    LEFT JOIN covers ON covers.url = cover_url
    LEFT JOIN downloads USING (isbn)
    LEFT JOIN positions USING (isbn)
  ''';

  /// The books in the library, and downloaded ones that were removed from it.
  List<StoredBook> readBooks() {
    final authors = <String, List<String>>{};
    for (final row in _db.select(
      'SELECT isbn, name FROM book_authors ORDER BY isbn, place',
    )) {
      authors
          .putIfAbsent(row['isbn'] as String, () => [])
          .add(row['name'] as String);
    }
    return [
      for (final row in _db.select(
        "$_shownBooks WHERE is_owned = 1 OR status = 'done' "
        'ORDER BY is_owned DESC, place',
      ))
        _book(row, authors[row['isbn']] ?? const []),
    ];
  }

  StoredBook? readBook(String isbn) {
    final rows = _db.select('$_shownBooks WHERE isbn = ?', [isbn]);
    if (rows.isEmpty) return null;
    return _book(rows.single, _names('book_authors', isbn));
  }

  List<String> _names(String table, String isbn) => [
    for (final row in _db.select(
      'SELECT name FROM $table WHERE isbn = ? ORDER BY place',
      [isbn],
    ))
      row['name'] as String,
  ];

  static StoredBook _book(Row row, List<String> authors) => (
    isbn: row['isbn'] as String,
    title: row['title'] as String,
    authors: authors,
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
    progress: switch (_duration(row['time_ms'])) {
      final time? => (
        time: time,
        duration: _duration(row['file_ms']),
        listenedAt: _date(row['listened_at'])!,
      ),
      null => null,
    },
  );

  static Duration? _duration(Object? milliseconds) =>
      milliseconds is int ? Duration(milliseconds: milliseconds) : null;

  static DateTime? _date(Object? milliseconds) => milliseconds is int
      ? DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true)
      : null;

  StoredDetails? readDetails(String isbn) {
    final rows = _db.select(
      'SELECT subtitle, series, series_number, duration_ms, publisher, '
      'published_at, description FROM books WHERE isbn = ?',
      [isbn],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    return (
      subtitle: row['subtitle'] as String?,
      narrators: _names('book_narrators', isbn),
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
    _db
      ..execute('UPDATE books SET is_owned = 0')
      ..execute('DELETE FROM book_authors')
      ..execute('DELETE FROM book_narrators');
    final insertBook = _db.prepare('''
      INSERT INTO books VALUES (?1, ?2, ?3, 1, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)
      ON CONFLICT DO UPDATE SET
        title = ?2, place = ?3, is_owned = 1, subtitle = ?4, series = ?5,
        series_number = ?6, description = ?7, publisher = ?8, published_at = ?9,
        duration_ms = ?10, cover_url = ?11
    ''');
    final insertAuthor = _db.prepare(
      'INSERT INTO book_authors VALUES (?, ?, ?)',
    );
    final insertNarrator = _db.prepare(
      'INSERT INTO book_narrators VALUES (?, ?, ?)',
    );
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
        ]);
        for (final (place, name) in book.authors.indexed) {
          insertAuthor.execute([book.isbn, place, name]);
        }
        for (final (place, name) in book.narrators.indexed) {
          insertNarrator.execute([book.isbn, place, name]);
        }
      }
    } finally {
      insertBook.close();
      insertAuthor.close();
      insertNarrator.close();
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

  /// Does nothing for a book that is downloaded.
  void queueDownload(String isbn, DateTime time) => _db.execute(
    '''
    INSERT INTO downloads (isbn, status, queued_at) VALUES (?1, 'queued', ?2)
    ON CONFLICT DO UPDATE SET status = 'queued', queued_at = ?2, problem = NULL
      WHERE status = 'failed'
    ''',
    [isbn, time.millisecondsSinceEpoch],
  );

  /// Stops the downloads that wait, because there is no login.
  void pauseDownloads() => _db.execute(
    "UPDATE downloads SET status = 'failed', problem = ? "
    "WHERE status = 'queued'",
    [DownloadProblem.signedOut.name],
  );

  /// Queues the downloads that only stopped because there was no login.
  void continueDownloads() => _db.execute(
    "UPDATE downloads SET status = 'queued', problem = NULL WHERE problem = ?",
    [DownloadProblem.signedOut.name],
  );

  /// The ISBN of the book to download next.
  String? nextDownload() =>
      _db
              .select(
                "SELECT isbn FROM downloads WHERE status = 'queued' "
                'ORDER BY queued_at, isbn LIMIT 1',
              )
              .firstOrNull?['isbn']
          as String?;

  void writeValidator(String isbn, String? validator) => _db.execute(
    'UPDATE downloads SET validator = ? WHERE isbn = ?',
    [validator, isbn],
  );

  void failDownload(String isbn, DownloadProblem problem) => _db.execute(
    "UPDATE downloads SET status = 'failed', problem = ? WHERE isbn = ?",
    [problem.name, isbn],
  );

  void finishDownload(
    String isbn, {
    required String file,
    required List<({Duration duration, String? chapterTitle})> tracks,
  }) => _transaction(() {
    _db
      ..execute(
        "UPDATE downloads SET status = 'done', file = ?, validator = NULL, "
        'problem = NULL WHERE isbn = ?',
        [file, isbn],
      )
      ..execute('DELETE FROM tracks WHERE isbn = ?', [isbn]);
    for (final (place, track) in tracks.indexed) {
      _db.execute('INSERT INTO tracks VALUES (?, ?, ?, ?)', [
        isbn,
        place,
        track.duration.inMilliseconds,
        track.chapterTitle,
      ]);
    }
  });

  /// Forgets a download whose file is gone. The position stays.
  void forgetDownload(String isbn) =>
      _db.execute('DELETE FROM downloads WHERE isbn = ?', [isbn]);

  /// How long each track of the downloaded audio is.
  List<Duration> readTracks(String isbn) => [
    for (final row in _db.select(
      'SELECT duration_ms FROM tracks WHERE isbn = ? ORDER BY place',
      [isbn],
    ))
      Duration(milliseconds: row['duration_ms'] as int),
  ];

  StoredPosition? readPosition(String isbn) {
    final rows = _db.select(
      'SELECT track, offset_ms FROM positions WHERE isbn = ?',
      [isbn],
    );
    if (rows.isEmpty) return null;
    return (
      track: rows.single['track'] as int,
      offset: Duration(milliseconds: rows.single['offset_ms'] as int),
    );
  }

  /// Does nothing if the book is gone, such as after removing the account.
  void writePosition(
    String isbn,
    StoredPosition position,
    StoredProgress progress,
  ) => _db.execute(
    '''
    INSERT OR REPLACE INTO positions
    SELECT isbn, ?2, ?3, ?4, ?5, ?6 FROM books WHERE isbn = ?1
    ''',
    [
      isbn,
      position.track,
      position.offset.inMilliseconds,
      progress.listenedAt.millisecondsSinceEpoch,
      progress.time.inMilliseconds,
      progress.duration?.inMilliseconds,
    ],
  );
}
