part of 'database.dart';

/// The places that the listener saved.
extension BookmarkTables on AppDatabase {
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
}

StoredBookmark _bookmark(Row row) => StoredBookmark(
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
