part of 'database.dart';

/// See [AppDatabase.migrations]. Never change one that is here.
const _migrations = [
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
  '''
    -- Which book of Hardcover each one is, or null if it wasn't found.
    CREATE TABLE catalog_matches (
      isbn TEXT PRIMARY KEY REFERENCES books,
      book_id INTEGER,
      checked_at INTEGER NOT NULL
    ) STRICT;
    -- The series that those are in, by the IDs of Hardcover.
    CREATE TABLE catalog_places (
      book_id INTEGER NOT NULL,
      place INTEGER NOT NULL,
      series_id INTEGER NOT NULL,
      name TEXT NOT NULL,
      position REAL,
      PRIMARY KEY (book_id, place)
    ) STRICT, WITHOUT ROWID;
    ''',
  '''
    -- Now also says which books have several of a series in them. All books are looked up
    -- again for that.
    DELETE FROM catalog_matches;
    DROP TABLE catalog_places;
    CREATE TABLE catalog_places (
      book_id INTEGER NOT NULL,
      place INTEGER NOT NULL,
      series_id INTEGER NOT NULL,
      name TEXT NOT NULL,
      position REAL,
      is_compilation INTEGER NOT NULL,
      PRIMARY KEY (book_id, place)
    ) STRICT, WITHOUT ROWID;
    -- The series of Hardcover that were opened. Without a name if there is none.
    CREATE TABLE catalog_series (
      id INTEGER PRIMARY KEY,
      name TEXT,
      checked_at INTEGER NOT NULL
    ) STRICT;
    CREATE TABLE catalog_series_books (
      series_id INTEGER NOT NULL REFERENCES catalog_series,
      place INTEGER NOT NULL,
      book_id INTEGER NOT NULL,
      position REAL,
      label TEXT,
      is_compilation INTEGER NOT NULL,
      title TEXT NOT NULL,
      subtitle TEXT,
      -- As JSON, with the ID and the name of each.
      authors TEXT NOT NULL,
      cover_url TEXT,
      released_at INTEGER,
      release_year INTEGER,
      readers INTEGER NOT NULL,
      -- Of its audiobooks, as JSON.
      isbns TEXT NOT NULL,
      PRIMARY KEY (series_id, place)
    ) STRICT, WITHOUT ROWID;
    ''',
  '''
    -- Which book of Hardcover the listener said that one is, or null for none of them.
    -- Nothing else knows this.
    CREATE TABLE catalog_choices (
      isbn TEXT PRIMARY KEY REFERENCES books,
      book_id INTEGER
    ) STRICT;
    ''',
  '''
    -- Series and authors have the same books, so each is saved once now. The series can be
    -- asked for again, and so can who wrote the books in the library.
    DROP TABLE catalog_series_books;
    DELETE FROM catalog_series;
    UPDATE catalog_matches SET checked_at = 0 WHERE book_id IS NOT NULL;
    CREATE TABLE catalog_books (
      id INTEGER PRIMARY KEY,
      title TEXT NOT NULL,
      subtitle TEXT,
      -- As JSON, with the ID and the name of each.
      authors TEXT NOT NULL,
      kind TEXT NOT NULL,
      cover_url TEXT,
      released_at INTEGER,
      release_year INTEGER,
      readers INTEGER NOT NULL,
      -- Of its audiobooks, as JSON.
      isbns TEXT NOT NULL
    ) STRICT;
    CREATE TABLE catalog_series_books (
      series_id INTEGER NOT NULL REFERENCES catalog_series,
      place INTEGER NOT NULL,
      book_id INTEGER NOT NULL REFERENCES catalog_books,
      position REAL,
      label TEXT,
      is_compilation INTEGER NOT NULL,
      PRIMARY KEY (series_id, place)
    ) STRICT, WITHOUT ROWID;
    -- The authors that were opened. Without a name if there is none.
    CREATE TABLE catalog_authors (
      id INTEGER PRIMARY KEY,
      name TEXT,
      checked_at INTEGER NOT NULL
    ) STRICT;
    CREATE TABLE catalog_author_books (
      author_id INTEGER NOT NULL REFERENCES catalog_authors,
      place INTEGER NOT NULL,
      book_id INTEGER NOT NULL REFERENCES catalog_books,
      PRIMARY KEY (author_id, place)
    ) STRICT, WITHOUT ROWID;
    ''',
  '''
    -- What the listener would like to have, as Libro.fm says. Its books aren't in `books`.
    CREATE TABLE wishlist (
      isbn TEXT PRIMARY KEY,
      place INTEGER NOT NULL,
      title TEXT NOT NULL,
      -- As JSON.
      authors TEXT NOT NULL,
      cover_url TEXT
    ) STRICT, WITHOUT ROWID;
    ''',
];
