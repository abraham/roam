import 'package:libroam/model/download_state.dart';
import 'package:libroam/model/load_problem.dart';
import 'package:libroam/model/settings.dart';
import 'package:librofm/librofm.dart';
import 'package:sqlite3/sqlite3.dart';

typedef StoredAccount = ({String id, String email});

/// What the library shows of a book.
typedef StoredBook = ({
  String isbn,
  String title,
  String? subtitle,
  List<String> authors,
  List<String> narrators,
  String? series,
  num? seriesNumber,
  String? coverUrl,

  /// From the cover, once it was downloaded.
  int? color,

  /// According to Libro.fm.
  Duration? duration,
  StoredDownload? download,
  StoredProgress? progress,

  /// How fast to play it, in percent.
  int speed,

  /// Whether [speed] is only of this book.
  bool hasOwnSpeed,

  /// By the listener, on any device. Libro.fm calls that hidden.
  bool isArchived,
});

/// The rest of what is known about a book.
typedef StoredDetails = ({
  String? subtitle,
  List<String> narrators,
  List<String> genres,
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

/// Where the listener is in a book, and what Libro.fm knows about it.
typedef StoredProgress = ({
  StoredPosition position,

  /// The position as time in the whole book, which also works after its tracks
  /// were removed with the download. Null if the tracks were never known, or don't
  /// have the position.
  Duration? time,

  /// Of the whole book, as far as [time] is about it.
  Duration? duration,
  DateTime listenedAt,

  /// When any of this last changed, which decides between two devices.
  DateTime changedAt,
  bool isFinished,

  /// Whether Libro.fm has it.
  bool isSynced,

  /// Saved without knowing the position in Libro.fm, so that one can be further
  /// along although it is older.
  bool isBeforeSync,

  /// When the position itself changed, unlike [changedAt] not by marking the book as
  /// finished. Null if nobody has played it yet.
  DateTime? movedAt,

  /// Whether the listener changed [isFinished] since Libro.fm heard about it.
  bool isFinishNew,

  /// Whether the listener archived the book, or brought it back, since Libro.fm heard
  /// about it. Null if they did neither.
  bool? wantsHidden,
});

/// A change that Libro.fm doesn't have yet.
typedef UnsyncedProgress = ({
  String isbn,
  StoredPosition position,
  DateTime changedAt,

  /// What to tell Libro.fm about when the listener was there. Archiving a book isn't
  /// listening to it.
  DateTime listenedAt,
  bool isHidden,

  /// If it isn't [changedAt], Libro.fm can have a newer position.
  DateTime? movedAt,

  /// Null if the listener didn't change it.
  bool? isFinished,
});

enum BookmarkKind {
  /// Made on this device, and nowhere else.
  own,

  /// Made in one of Libro.fm's apps.
  libroFm,

  /// Where the sleep timer paused. Each book has at most one.
  sleepStop,
}

typedef StoredBookmark = ({
  String id,
  String isbn,
  BookmarkKind kind,
  StoredPosition position,

  /// The position in the whole book, and the title of its chapter, which also work
  /// after the tracks were removed with the download. Null if they aren't known.
  Duration? time,
  String? chapterTitle,
  String note,
  DateTime createdAt,
  DateTime changedAt,

  /// Whether the listener changed one of Libro.fm on this device.
  bool isEdited,

  /// Only for one of Libro.fm, which would come back otherwise.
  bool isDeleted,
});

typedef StoredTrack = ({Duration duration, String? chapterTitle});

typedef StoredFile = ({String isbn, String? file, int? bytes});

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
    '''
    -- Has to be sent back with positions. Null until the next refresh.
    ALTER TABLE books ADD COLUMN is_hidden INTEGER;
    ALTER TABLE downloads ADD COLUMN bytes INTEGER;
    ALTER TABLE positions ADD COLUMN changed_at INTEGER NOT NULL DEFAULT 0;
    ALTER TABLE positions ADD COLUMN is_finished INTEGER NOT NULL DEFAULT 0;
    -- When track and offset_ms changed, but not is_finished.
    ALTER TABLE positions ADD COLUMN moved_at INTEGER;
    -- Whether the listener changed is_finished since Libro.fm heard about it.
    ALTER TABLE positions ADD COLUMN is_finish_new INTEGER NOT NULL DEFAULT 0;
    ALTER TABLE positions ADD COLUMN is_synced INTEGER NOT NULL DEFAULT 0;
    ALTER TABLE positions ADD COLUMN is_before_sync INTEGER NOT NULL DEFAULT 0;
    UPDATE positions SET
      changed_at = listened_at,
      is_before_sync = 1,
      moved_at = listened_at,
      is_finished = coalesce(time_ms >= duration_ms - 1000, 0),
      is_finish_new = coalesce(time_ms >= duration_ms - 1000, 0);
    ''',
    '''
    -- What the listener chose for all books. Speeds are in percent.
    CREATE TABLE settings (
      only_one INTEGER PRIMARY KEY CHECK (only_one = 1),
      skip_back_ms INTEGER NOT NULL,
      skip_forward_ms INTEGER NOT NULL,
      speed INTEGER NOT NULL
    ) STRICT;
    -- Null for the one in settings.
    ALTER TABLE books ADD COLUMN speed INTEGER;
    CREATE TABLE bookmarks (
      id TEXT PRIMARY KEY,
      isbn TEXT NOT NULL REFERENCES books,
      kind TEXT NOT NULL CHECK (kind IN ('own', 'libroFm', 'sleepStop')),
      track INTEGER NOT NULL,
      offset_ms INTEGER NOT NULL,
      time_ms INTEGER,
      chapter_title TEXT,
      note TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      changed_at INTEGER NOT NULL,
      is_edited INTEGER NOT NULL,
      is_deleted INTEGER NOT NULL
    ) STRICT, WITHOUT ROWID;
    CREATE INDEX bookmarks_of_book ON bookmarks (isbn);
    ''',
    '''
    ALTER TABLE settings ADD COLUMN sort TEXT NOT NULL DEFAULT 'newest';
    ''',
    '''
    -- The changed_at of Libro.fm that is_hidden is from, since its answers can be older
    -- than what it was told.
    ALTER TABLE books ADD COLUMN hidden_at INTEGER;
    -- What the listener chose since Libro.fm heard about it, or null.
    ALTER TABLE positions ADD COLUMN wants_hidden INTEGER;
    ''',
    '''
    -- Empty until the next refresh.
    CREATE TABLE book_genres (
      isbn TEXT NOT NULL REFERENCES books,
      place INTEGER NOT NULL,
      name TEXT NOT NULL,
      PRIMARY KEY (isbn, place)
    ) STRICT, WITHOUT ROWID;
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

  /// Because the listener asked for it. Leaves nothing of the account. Settings
  /// aren't about it.
  void deleteAccount() => _transaction(() {
    for (final table in const [
      'bookmarks',
      'positions',
      'tracks',
      'downloads',
      'book_authors',
      'book_narrators',
      'book_genres',
      'books',
      'covers',
      'refreshes',
      'account',
    ]) {
      _db.execute('DELETE FROM $table');
    }
  });

  static const _progressColumns = '''
    track, offset_ms, time_ms, positions.duration_ms AS file_ms, listened_at,
      changed_at, is_finished, is_synced, is_before_sync, moved_at, is_finish_new,
      wants_hidden
  ''';

  static const _shownBooks =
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

  static StoredBook _book(
    Row row,
    List<String> authors,
    List<String> narrators,
  ) => (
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

  static StoredProgress _progress(Row row) => (
    position: _position(row),
    time: _duration(row['time_ms']),
    duration: _duration(row['file_ms']),
    listenedAt: _date(row['listened_at'])!,
    changedAt: _date(row['changed_at'])!,
    isFinished: row['is_finished'] == 1,
    isSynced: row['is_synced'] == 1,
    isBeforeSync: row['is_before_sync'] == 1,
    movedAt: _date(row['moved_at']),
    isFinishNew: row['is_finish_new'] == 1,
    wantsHidden: _bool(row['wants_hidden']),
  );

  static StoredPosition _position(Row row) => (
    track: row['track'] as int,
    offset: Duration(milliseconds: row['offset_ms'] as int),
  );

  static Duration? _duration(Object? milliseconds) =>
      milliseconds is int ? Duration(milliseconds: milliseconds) : null;

  static bool? _bool(Object? value) => value == null ? null : value == 1;

  static int? _int(bool? value) => switch (value) {
    true => 1,
    false => 0,
    null => null,
  };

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
      genres: _names('book_genres', isbn),
      series: row['series'] as String?,
      seriesNumber: row['series_number'] as num?,
      duration: _duration(row['duration_ms']),
      publisher: row['publisher'] as String?,
      publishedAt: _date(row['published_at']),
      description: row['description'] as String?,
    );
  }

  /// Whether an answer of Libro.fm from the time ?13 isn't older than what it was told.
  static const _isHiddenNew = 'hidden_at IS NULL OR ?13 >= hidden_at';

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
          _int(book.state?.isHidden),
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
    required int bytes,
    required List<StoredTrack> tracks,
  }) => _transaction(() {
    _db
      ..execute(
        "UPDATE downloads SET status = 'done', file = ?, bytes = ?, "
        'validator = NULL, problem = NULL WHERE isbn = ?',
        [file, bytes, isbn],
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

  /// The books that have a download, in any state, by title.
  List<StoredFile> readDownloads() => [
    for (final row in _db.select(
      'SELECT isbn, file, bytes FROM downloads JOIN books USING (isbn) '
      'ORDER BY title, isbn',
    ))
      (
        isbn: row['isbn'] as String,
        file: row['file'] as String?,
        bytes: row['bytes'] as int?,
      ),
  ];

  /// For books that were downloaded before this was saved.
  void writeBytes(String isbn, int bytes) => _db.execute(
    'UPDATE downloads SET bytes = ? WHERE isbn = ?',
    [bytes, isbn],
  );

  /// The tracks of the downloaded audio, or none.
  List<StoredTrack> readTracks(String isbn) => [
    for (final row in _db.select(
      'SELECT duration_ms, chapter_title FROM tracks WHERE isbn = ? '
      'ORDER BY place',
      [isbn],
    ))
      (
        duration: Duration(milliseconds: row['duration_ms'] as int),
        chapterTitle: row['chapter_title'] as String?,
      ),
  ];

  StoredProgress? readProgress(String isbn) {
    final rows = _db.select(
      'SELECT $_progressColumns FROM positions WHERE isbn = ?',
      [isbn],
    );
    return rows.isEmpty ? null : _progress(rows.single);
  }

  /// Saves what the listener did on this device, which Libro.fm doesn't know yet.
  ///
  /// [isFinished] and [isHidden] are null if that didn't change, and [hasMoved] is
  /// false if only they did. Does nothing if the book is gone, such as after removing
  /// the account.
  void writeProgress(
    String isbn,
    StoredPosition position, {
    required Duration? time,
    required Duration? duration,
    required DateTime listenedAt,
    required DateTime changedAt,
    bool hasMoved = true,
    bool? isFinished,
    bool? isHidden,
  }) => _db.execute(
    '''
    INSERT INTO positions (
      isbn, track, offset_ms, listened_at, time_ms, duration_ms, changed_at,
      is_finished, is_finish_new, moved_at, is_before_sync, wants_hidden
    )
    -- Without is_hidden, nobody has asked Libro.fm about this book yet.
    SELECT isbn, ?2, ?3, ?4, ?5, ?6, ?7, coalesce(?8, 0), ?8 IS NOT NULL, iif(?9, ?7, NULL),
      is_hidden IS NULL, ?10
    FROM books WHERE isbn = ?1
    ON CONFLICT DO UPDATE SET
      track = ?2, offset_ms = ?3, listened_at = ?4, time_ms = ?5,
      duration_ms = ?6, changed_at = ?7, is_synced = 0,
      is_finished = coalesce(?8, is_finished),
      is_finish_new = is_finish_new OR ?8 IS NOT NULL,
      moved_at = iif(?9, ?7, moved_at),
      wants_hidden = coalesce(?10, wants_hidden)
    ''',
    [
      isbn,
      position.track,
      position.offset.inMilliseconds,
      listenedAt.millisecondsSinceEpoch,
      time?.inMilliseconds,
      duration?.inMilliseconds,
      changedAt.millisecondsSinceEpoch,
      _int(isFinished),
      hasMoved ? 1 : 0,
      _int(isHidden),
    ],
  );

  /// Replaces positions after comparing them with those of Libro.fm.
  void replaceProgress(Map<String, StoredProgress> all) => _transaction(() {
    for (final MapEntry(key: isbn, value: progress) in all.entries) {
      _db.execute(
        '''
        INSERT OR REPLACE INTO positions (
          isbn, track, offset_ms, listened_at, time_ms, duration_ms, changed_at,
          is_finished, is_synced, is_before_sync, moved_at, is_finish_new,
          wants_hidden
        )
        SELECT isbn, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13
        FROM books WHERE isbn = ?1
        ''',
        [
          isbn,
          progress.position.track,
          progress.position.offset.inMilliseconds,
          progress.listenedAt.millisecondsSinceEpoch,
          progress.time?.inMilliseconds,
          progress.duration?.inMilliseconds,
          progress.changedAt.millisecondsSinceEpoch,
          progress.isFinished ? 1 : 0,
          progress.isSynced ? 1 : 0,
          progress.isBeforeSync ? 1 : 0,
          progress.movedAt?.millisecondsSinceEpoch,
          progress.isFinishNew ? 1 : 0,
          _int(progress.wantsHidden),
        ],
      );
    }
  });

  /// What Libro.fm said about one book since the library was updated. Does nothing if
  /// that is from before what it was told.
  void writeHidden(
    String isbn, {
    required bool isHidden,
    required DateTime? changedAt,
  }) => _db.execute(
    'UPDATE books SET is_hidden = ?1, hidden_at = ?2 '
    'WHERE isbn = ?3 AND (hidden_at IS NULL OR ?2 >= hidden_at)',
    [isHidden ? 1 : 0, changedAt?.millisecondsSinceEpoch, isbn],
  );

  /// Where a position is in the whole book, once its tracks are known.
  void writeTime(String isbn, Duration? time, Duration duration) => _db.execute(
    'UPDATE positions SET time_ms = ?, duration_ms = ? WHERE isbn = ?',
    [time?.inMilliseconds, duration.inMilliseconds, isbn],
  );

  Settings readSettings() {
    final row = _db
        .select(
          'SELECT skip_back_ms, skip_forward_ms, speed, sort FROM settings',
        )
        .firstOrNull;
    if (row == null) return const Settings();
    return Settings(
      skipBack: Duration(milliseconds: row['skip_back_ms'] as int),
      skipForward: Duration(milliseconds: row['skip_forward_ms'] as int),
      speed: row['speed'] as int,
      sort: LibrarySort.values.byName(row['sort'] as String),
    );
  }

  void writeSettings(Settings settings) => _db.execute(
    '''
    INSERT OR REPLACE INTO settings
      (only_one, skip_back_ms, skip_forward_ms, speed, sort)
      VALUES (1, ?, ?, ?, ?)
    ''',
    [
      settings.skipBack.inMilliseconds,
      settings.skipForward.inMilliseconds,
      settings.speed,
      settings.sort.name,
    ],
  );

  void writeSpeed(String isbn, int speed) =>
      _db.execute('UPDATE books SET speed = ? WHERE isbn = ?', [speed, isbn]);

  /// Of one book, or of all. Has the deleted ones too.
  List<StoredBookmark> readBookmarks([String? isbn]) => [
    for (final row in _db.select(
      'SELECT * FROM bookmarks WHERE ?1 IS NULL OR isbn = ?1 '
      'ORDER BY track, offset_ms, id',
      [isbn],
    ))
      _bookmark(row),
  ];

  StoredBookmark? readBookmark(String id) {
    final rows = _db.select('SELECT * FROM bookmarks WHERE id = ?', [id]);
    return rows.isEmpty ? null : _bookmark(rows.single);
  }

  static StoredBookmark _bookmark(Row row) => (
    id: row['id'] as String,
    isbn: row['isbn'] as String,
    kind: BookmarkKind.values.byName(row['kind'] as String),
    position: _position(row),
    time: _duration(row['time_ms']),
    chapterTitle: row['chapter_title'] as String?,
    note: row['note'] as String,
    createdAt: _date(row['created_at'])!,
    changedAt: _date(row['changed_at'])!,
    isEdited: row['is_edited'] == 1,
    isDeleted: row['is_deleted'] == 1,
  );

  /// Adds or replaces [changed], and deletes the ones with the IDs in [gone]. Does
  /// nothing for books that are gone, such as after removing the account.
  void writeBookmarks(
    Iterable<StoredBookmark> changed, {
    Iterable<String> gone = const [],
  }) => _transaction(() {
    for (final bookmark in changed) {
      _db.execute(
        '''
        INSERT OR REPLACE INTO bookmarks (
          isbn, id, kind, track, offset_ms, time_ms, chapter_title, note,
          created_at, changed_at, is_edited, is_deleted
        )
        SELECT isbn, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12
        FROM books WHERE isbn = ?1
        ''',
        [
          bookmark.isbn,
          bookmark.id,
          bookmark.kind.name,
          bookmark.position.track,
          bookmark.position.offset.inMilliseconds,
          bookmark.time?.inMilliseconds,
          bookmark.chapterTitle,
          bookmark.note,
          bookmark.createdAt.millisecondsSinceEpoch,
          bookmark.changedAt.millisecondsSinceEpoch,
          bookmark.isEdited ? 1 : 0,
          bookmark.isDeleted ? 1 : 0,
        ],
      );
    }
    for (final id in gone) {
      _db.execute('DELETE FROM bookmarks WHERE id = ?', [id]);
    }
  });

  /// The bookmarks and notes that only exist on this device.
  int countOwnBookmarks() =>
      _db
              .select(
                "SELECT count(*) AS count FROM bookmarks WHERE kind = 'own' "
                "OR kind = 'libroFm' AND is_edited = 1 AND is_deleted = 0",
              )
              .single['count']
          as int;

  static const _unsynced =
      'FROM positions JOIN books USING (isbn) WHERE is_synced = 0';

  /// Leaves out books of which it isn't known yet what to send.
  List<UnsyncedProgress> readUnsynced() => [
    for (final row in _db.select(
      'SELECT isbn, track, offset_ms, changed_at, is_finished, is_finish_new, '
      'moved_at, coalesce(wants_hidden, is_hidden) AS hide, '
      // Libro.fm's own apps take finishing a book for listening to it.
      'iif(wants_hidden IS NOT NULL AND is_finish_new = 0 '
      'AND moved_at IS NOT changed_at, listened_at, changed_at) AS heard_at '
      '$_unsynced AND is_before_sync = 0 '
      'AND is_hidden IS NOT NULL ORDER BY changed_at LIMIT 100',
    ))
      (
        isbn: row['isbn'] as String,
        position: _position(row),
        changedAt: _date(row['changed_at'])!,
        listenedAt: _date(row['heard_at'])!,
        isHidden: row['hide'] == 1,
        movedAt: _date(row['moved_at']),
        isFinished: row['is_finish_new'] == 1 ? row['is_finished'] == 1 : null,
      ),
  ];

  int countUnsynced() =>
      _db.select('SELECT count(*) AS count $_unsynced').single['count'] as int;

  /// The change at [changedAt] doesn't have to be sent anymore, but another one since
  /// does. [isHidden] is what Libro.fm accepted along with it, or null if it didn't.
  void markSynced(
    String isbn,
    DateTime changedAt, {
    required bool? isHidden,
  }) => _transaction(() {
    final time = changedAt.millisecondsSinceEpoch;
    if (isHidden != null) {
      // Another device can have changed it before this answer came.
      _db.execute(
        'UPDATE books SET is_hidden = ?1, hidden_at = ?2 '
        'WHERE isbn = ?3 AND (hidden_at IS NULL OR ?2 >= hidden_at)',
        [isHidden ? 1 : 0, time, isbn],
      );
    } else {
      // Libro.fm doesn't have the book anymore, so only the listener decides.
      _db.execute(
        'UPDATE books SET is_hidden = p.wants_hidden FROM positions p '
        'WHERE p.isbn = books.isbn AND p.isbn = ? AND p.changed_at = ? '
        'AND p.wants_hidden IS NOT NULL',
        [isbn, time],
      );
    }
    _db.execute(
      'UPDATE positions SET is_synced = 1, is_finish_new = 0, '
      'wants_hidden = NULL WHERE isbn = ? AND changed_at = ?',
      [isbn, time],
    );
  });
}
