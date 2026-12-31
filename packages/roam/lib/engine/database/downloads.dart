part of 'database.dart';

/// The queue of downloads, and what is known about the finished ones.
extension DownloadTables on AppDatabase {
  /// Does nothing for a book that is downloaded. It comes after all others, also if they
  /// were queued in the same millisecond.
  void queueDownload(String isbn, DateTime time) => _db.execute(
    '''
    INSERT INTO downloads (isbn, status, queued_at) VALUES (?1, 'queued', MAX(?2,
      (SELECT COALESCE(MAX(queued_at) + 1, 0) FROM downloads WHERE status = 'queued')))
    ON CONFLICT DO UPDATE
      SET status = 'queued', queued_at = excluded.queued_at, problem = NULL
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
}
