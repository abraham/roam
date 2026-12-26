import 'package:libroam/model/download_state.dart';
import 'package:sqlite3/sqlite3.dart';

typedef StoredAccount = ({String id, String email});

typedef StoredBook = ({
  String isbn,
  String title,
  List<String> authors,
  StoredDownload? download,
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
  static const _migrations = [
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
      if (db.userVersion > _migrations.length) {
        throw StateError('The database is from a newer version of the app');
      }
      final database = AppDatabase._(db);
      for (var v = db.userVersion; v < _migrations.length; v++) {
        database._transaction(() {
          db
            ..execute(_migrations[v])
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

  static const _shownBooks = '''
    SELECT isbn, title, status, problem, validator, file
    FROM books LEFT JOIN downloads USING (isbn)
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
    return _book(rows.single, [
      for (final row in _db.select(
        'SELECT name FROM book_authors WHERE isbn = ? ORDER BY place',
        [isbn],
      ))
        row['name'] as String,
    ]);
  }

  static StoredBook _book(Row row, List<String> authors) => (
    isbn: row['isbn'] as String,
    title: row['title'] as String,
    authors: authors,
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
  );

  /// Replaces what is known about the library. [books] has to be all of it.
  ///
  /// Books that are missing are only marked, so their downloads and positions
  /// stay.
  void writeLibrary(
    List<({String isbn, String title, List<String> authors})> books,
  ) => _transaction(() {
    _db.execute('UPDATE books SET is_owned = 0');
    _db.execute('DELETE FROM book_authors');
    for (final (place, book) in books.indexed) {
      _db.execute(
        '''
        INSERT INTO books VALUES (?1, ?2, ?3, 1)
        ON CONFLICT DO UPDATE SET title = ?2, place = ?3, is_owned = 1
        ''',
        [book.isbn, book.title, place],
      );
      for (final (place, name) in book.authors.indexed) {
        _db.execute('INSERT INTO book_authors VALUES (?, ?, ?)', [
          book.isbn,
          place,
          name,
        ]);
      }
    }
  });

  /// Does nothing for a book that is downloaded.
  void queueDownload(String isbn, DateTime time) => _db.execute(
    '''
    INSERT INTO downloads (isbn, status, queued_at) VALUES (?1, 'queued', ?2)
    ON CONFLICT DO UPDATE SET status = 'queued', queued_at = ?2, problem = NULL
      WHERE status = 'failed'
    ''',
    [isbn, time.millisecondsSinceEpoch],
  );

  /// Queues the downloads that only failed because there was no login.
  void queueSignedOutDownloads() => _db.execute(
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

  void writePosition(String isbn, StoredPosition position, DateTime time) =>
      _db.execute('INSERT OR REPLACE INTO positions VALUES (?, ?, ?, ?)', [
        isbn,
        position.track,
        position.offset.inMilliseconds,
        time.millisecondsSinceEpoch,
      ]);
}
