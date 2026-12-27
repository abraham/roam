part of 'database.dart';

/// Where the listener is in each book, and what of that Libro.fm has. Marking a book as
/// finished and archiving it belong to that, since they are sent along.
extension PositionTables on AppDatabase {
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
      UnsyncedProgress(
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

const _progressColumns = '''
  track, offset_ms, time_ms, positions.duration_ms AS file_ms, listened_at,
    changed_at, is_finished, is_synced, is_before_sync, moved_at, is_finish_new,
    wants_hidden
''';

StoredProgress _progress(Row row) => StoredProgress(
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

const _unsynced = 'FROM positions JOIN books USING (isbn) WHERE is_synced = 0';
