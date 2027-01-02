import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardcover/hardcover.dart';
import 'package:librofm/librofm.dart';
import 'package:roam/engine/database/database.dart';
import 'package:roam/model/download_state.dart';
import 'package:roam/model/load_problem.dart';
import 'package:roam/model/settings.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory folder;
  late String path;

  setUp(() {
    folder = Directory.systemTemp.createTempSync();
    path = '${folder.path}/test.db';
  });
  tearDown(() => folder.deleteSync(recursive: true));

  const book = Book(isbn: '1', title: 'One', authors: ['A', 'B']);
  final time = DateTime.utc(2026, 12, 26);

  void writeTrack(
    AppDatabase database,
    String isbn,
    int track, {
    DateTime? changedAt,
    bool? isFinished,
  }) => database.writeProgress(
    isbn,
    (track: track, offset: Duration.zero),
    time: const Duration(minutes: 9),
    duration: null,
    listenedAt: time,
    changedAt: changedAt ?? time,
    isFinished: isFinished,
  );

  AppDatabase open() {
    final database = AppDatabase.open(path);
    addTearDown(database.close);
    return database;
  }

  const match = HardcoverBook(
    id: 7,
    title: 'One',
    series: [SeriesPlace(seriesId: 4, name: 'A Series', position: 1.5)],
  );

  test('keeps everything when it is opened again', () {
    final before = AppDatabase.open(path)
      ..writeAccount((id: '1', email: 'a@b.test'))
      ..writeLibrary([book], time);
    writeTrack(before, '1', 2);
    before.close();
    final database = open();
    expect(database.readAccount()?.id, '1');
    expect(database.readBooks().single.authors, ['A', 'B']);
    expect(database.readBooks().single.progress?.listenedAt, time);
    expect(database.readProgress('1')?.position.track, 2);
    expect(database.readRefresh().updatedAt, time);
  });

  test('keeps what was saved by the first version', () {
    sqlite3.open(path)
      ..execute(AppDatabase.migrations.first)
      ..execute('''
        INSERT INTO account VALUES (1, '7', 'a@b.test');
        INSERT INTO books VALUES ('1', 'One', 0, 1), ('2', 'Two', 1, 1);
        INSERT INTO book_authors VALUES ('1', 0, 'A');
        INSERT INTO downloads VALUES ('1', 'done', 0, NULL, NULL, '1.m4b');
        INSERT INTO tracks VALUES
          ('1', 0, 1000, NULL), ('1', 1, 2000, NULL), ('1', 2, 3000, 'End');
        INSERT INTO positions VALUES ('1', 2, 500, 1000), ('2', 3, 500, 1000);
      ''')
      ..userVersion = 1
      ..close();

    final database = open();
    expect(database.readAccount()?.id, '7');
    final [first, second] = database.readBooks();
    expect(first.download?.file, '1.m4b');
    expect(first.progress?.time, const Duration(milliseconds: 3500));
    expect(first.progress?.duration, const Duration(seconds: 6));
    expect(first.progress?.position.track, 2);
    // Without its tracks, the time isn't known. The position stays anyway.
    expect(second.progress?.time, isNull);
    expect(second.progress?.position.track, 3);
  });

  test('is careful with positions from before there was a sync', () {
    final old = sqlite3.open(path);
    for (final migration in AppDatabase.migrations.take(2)) {
      old.execute(migration);
    }
    old
      ..execute('''
        INSERT INTO books (isbn, title, place, is_owned)
          VALUES ('1', 'One', 0, 1), ('2', 'Two', 1, 1);
        INSERT INTO downloads VALUES ('1', 'done', 0, NULL, NULL, '1.m4b');
        INSERT INTO positions VALUES
          ('1', 2, 500, 1000, 9500, 60000), ('2', 3, 500, 1000, 59500, 60000);
      ''')
      ..userVersion = 2
      ..close();

    final database = open();
    final [first, second] = database.readBooks();
    final progress = first.progress!;
    final savedAt = DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true);
    expect(progress.position, (
      track: 2,
      offset: const Duration(milliseconds: 500),
    ));
    expect(progress.time, const Duration(milliseconds: 9500));
    expect(progress.duration, const Duration(minutes: 1));
    expect(progress.listenedAt, savedAt);
    expect(progress.changedAt, savedAt);
    expect(progress.movedAt, savedAt);
    expect(progress.isBeforeSync, isTrue);
    expect(progress.isSynced, isFalse);
    expect(progress.isFinished, isFalse);
    expect(progress.isFinishNew, isFalse);
    expect(progress.wantsHidden, isNull);
    expect(second.progress?.isFinished, isTrue);
    expect(database.readDownloads(), [(isbn: '1', file: '1.m4b', bytes: null)]);
    // Libro.fm can have a better one, so these can't be sent yet.
    expect(database.readUnsynced(), isEmpty);
    expect(database.countUnsynced(), 2);
  });

  test('keeps what was saved before there were settings', () {
    final old = sqlite3.open(path);
    for (final migration in AppDatabase.migrations.take(3)) {
      old.execute(migration);
    }
    old
      ..execute('''
        INSERT INTO books (isbn, title, place, is_owned)
          VALUES ('1', 'One', 0, 1);
        INSERT INTO positions (isbn, track, offset_ms, listened_at)
          VALUES ('1', 2, 500, 1000);
      ''')
      ..userVersion = 3
      ..close();

    final database = open();
    final one = database.readBook('1')!;
    expect(one.progress?.position.track, 2);
    expect((one.speed, one.hasOwnSpeed), (100, false));
    expect(database.readSettings(), const Settings());
    expect(database.readBookmarks(), isEmpty);

    database
      ..writeSettings(const Settings(speed: 125))
      ..writeSpeed('1', 150)
      // The library doesn't know about it.
      ..writeLibrary([book], time);
    expect(database.readBook('1')?.speed, 150);
    expect(database.readSettings().speed, 125);
  });

  test('keeps the settings from before there was an order', () {
    final old = sqlite3.open(path);
    for (final migration in AppDatabase.migrations.take(4)) {
      old.execute(migration);
    }
    old
      ..execute('INSERT INTO settings VALUES (1, 5000, 45000, 150)')
      ..userVersion = 4
      ..close();
    const settings = Settings(
      skipBack: Duration(seconds: 5),
      skipForward: Duration(seconds: 45),
      speed: 150,
    );
    final database = open();
    expect(database.readSettings(), settings);
    final sorted = settings.copyWith(sort: LibrarySort.author);
    database.writeSettings(sorted);
    expect(database.readSettings(), sorted);
  });

  test('knows what is archived from before that was shown', () {
    final old = sqlite3.open(path);
    for (final migration in AppDatabase.migrations.take(5)) {
      old.execute(migration);
    }
    old
      ..execute('''
        INSERT INTO books (isbn, title, place, is_owned, is_hidden)
          VALUES ('1', 'One', 0, 1, 1), ('2', 'Two', 1, 1, 0),
            ('3', 'Three', 2, 1, NULL);
      ''')
      ..userVersion = 5
      ..close();
    expect(open().readBooks().map((book) => book.isArchived), [
      true,
      false,
      false,
    ]);
  });

  test('knows what Libro.fm does not have yet', () {
    final database = open()
      ..writeLibrary([
        const Book(
          isbn: '1',
          title: 'One',
          authors: [],
          state: BookState(isArchived: true),
        ),
        // Sending its position could hide it, or show it again.
        const Book(isbn: '2', title: 'Two', authors: []),
      ], time);
    writeTrack(database, '1', 1, isFinished: true);
    writeTrack(database, '2', 1);
    final sent = database.readUnsynced().single;
    expect(sent.isbn, '1');
    expect(sent.isHidden, isTrue);
    expect(sent.isFinished, isTrue);

    // It changed while it was sent.
    final later = time.add(const Duration(seconds: 1));
    writeTrack(database, '1', 2, changedAt: later);
    database.markSynced('1', sent.changedAt, isHidden: true);
    final again = database.readUnsynced().single;
    expect(again.position.track, 2);
    expect(again.isFinished, isTrue);

    database.markSynced('1', again.changedAt, isHidden: true);
    expect(database.readUnsynced(), isEmpty);
    // The listener didn't change that anymore.
    writeTrack(database, '1', 3, changedAt: later);
    expect(database.readUnsynced().single.isFinished, isNull);
    expect(database.readProgress('1')?.isFinished, isTrue);
  });

  test('a late answer does not undo what is archived elsewhere', () {
    Book hidden({required bool isHidden, required DateTime at}) => Book(
      isbn: '1',
      title: 'One',
      authors: const [],
      state: BookState(isArchived: isHidden, changedAt: at),
    );
    final database = open()
      ..writeLibrary([hidden(isHidden: false, at: time)], time);
    final later = time.add(const Duration(seconds: 1));
    writeTrack(database, '1', 1, changedAt: later);
    final latest = later.add(const Duration(seconds: 1));
    database
      ..writeLibrary([hidden(isHidden: true, at: latest)], time)
      ..markSynced('1', later, isHidden: false);
    expect(database.readBook('1')?.isArchived, isTrue);
  });

  test('is not touched when it is from a newer version', () {
    AppDatabase.open(path)
      ..writeLibrary([book], time)
      ..close();
    sqlite3.open(path)
      ..userVersion = 999
      ..close();
    expect(() => AppDatabase.open(path), throwsStateError);

    final db = sqlite3.open(path);
    addTearDown(db.close);
    expect(db.userVersion, 999);
    expect(db.select('SELECT * FROM books'), hasLength(1));
  });

  test('is not replaced when it cannot be read', () {
    final bytes = List.filled(4096, 42);
    File(path).writeAsBytesSync(bytes);
    expect(() => AppDatabase.open(path), throwsA(isA<SqliteException>()));
    expect(File(path).readAsBytesSync(), bytes);
  });

  test('changes the library completely or not at all', () {
    final database = open()..writeLibrary([book], time);
    const other = Book(isbn: '2', title: 'Two', authors: ['A']);
    expect(
      // The same author twice in the same place.
      () => database.writeLibrary([other, book, book], time),
      throwsA(isA<SqliteException>()),
    );
    expect(database.readBooks().map((book) => book.isbn), ['1']);
  });

  test('never gives the books to another account', () {
    final database = open()
      ..writeAccount((id: '1', email: 'a@b.test'))
      ..writeAccount((id: '2', email: 'c@d.test'));
    expect(database.readAccount(), (id: '1', email: 'a@b.test'));
  });

  test('remembers when the library was updated, also after failing', () {
    final database = open()
      ..writeLibrary([], time)
      ..writeFailedRefresh(LoadProblem.unreachable, time);
    expect(database.readRefresh(), (
      updatedAt: time,
      failedAt: time,
      problem: LoadProblem.unreachable,
    ));
    database.writeLibrary([], time);
    expect(database.readRefresh().problem, isNull);
  });

  test('has a series as it was, and what is in it now', () {
    const author = HardcoverAuthor(id: 3, name: 'Ann');
    HardcoverBook book(int id) => HardcoverBook(
      id: id,
      title: 'Book $id',
      subtitle: 'A Subtitle',
      authors: [author],
      coverUrl: Uri.parse('https://a.test/paperback.jpg'),
      audioCoverUrl: Uri.parse('https://a.test/square.jpg'),
      releaseDate: DateTime.utc(2031, 1, 31),
      releaseYear: 2031,
      readerCount: 12,
      audioIsbns: const ['9780000000001'],
    );
    final database = open();
    expect(database.readSeries(4), isNull);
    database.writeSeries(
      4,
      HardcoverSeries(
        // It was merged into this one.
        id: 5,
        name: 'A Series',
        books: [
          SeriesEntry(book: book(1), position: 1.5, label: '1.5'),
          SeriesEntry(book: book(2)),
        ],
        compilations: [
          SeriesEntry(book: book(3), label: '1-2', isCompilation: true),
        ],
      ),
      time,
    );
    final (:series, :checkedAt) = database.readSeries(4)!;
    expect((series!.name, checkedAt), ('A Series', time));
    final entry = series.books.first;
    expect((entry.position, entry.label), (1.5, '1.5'));
    expect(entry.book.title, 'Book 1');
    expect(entry.book.subtitle, 'A Subtitle');
    expect(entry.book.authors.single.name, 'Ann');
    expect('${entry.book.coverUrl}', 'https://a.test/square.jpg');
    expect(entry.book.releaseDate, DateTime.utc(2031, 1, 31));
    expect((entry.book.releaseYear, entry.book.readerCount), (2031, 12));
    expect(entry.book.audioIsbns, ['9780000000001']);
    expect(series.books.last.position, isNull);
    expect(series.compilations.single.label, '1-2');

    database.writeSeries(4, null, time);
    expect(database.readSeries(4)?.series, isNull);
  });

  test('has the books of an author with their series', () {
    const author = HardcoverAuthor(id: 3, name: 'Ann');
    const book = HardcoverBook(
      id: 1,
      title: 'Book 1',
      authors: [author],
      kind: BookKind.graphicNovel,
      series: [SeriesPlace(seriesId: 4, name: 'A Series', position: 1.5)],
    );
    const other = HardcoverBook(id: 2, title: 'Book 2', authors: [author]);
    final database = open();
    expect(database.readAuthor(3), isNull);
    database.writeAuthor(author, const [other, book], time);
    final (:found, :checkedAt) = database.readAuthor(3)!;
    expect((found!.author.name, checkedAt), ('Ann', time));
    expect([for (final book in found.books) book.id], [2, 1]);
    final read = found.books.last;
    expect((read.kind, read.authors.single.id), (BookKind.graphicNovel, 3));
    expect(
      (read.series.single.name, read.series.single.position),
      ('A Series', 1.5),
    );
    expect(database.readSeriesNames(), [(id: 4, name: 'A Series')]);

    // A series has the same book.
    database
      ..writeSeries(
        4,
        const HardcoverSeries(
          id: 4,
          name: 'A Series',
          books: [SeriesEntry(book: book, position: 1.5)],
        ),
        time,
      )
      ..writeAuthor(author, null, time);
    expect(database.readAuthor(3)?.found, isNull);
    expect(database.readSeries(4)?.series?.books.single.book.title, 'Book 1');
  });

  test('downloads books in the order they were asked for', () {
    final database = open()
      ..writeLibrary([
        for (final isbn in ['1', '2', '3']) Book(isbn: isbn, title: isbn),
      ], time);
    // At the same time, and with a clock that was changed.
    database
      ..queueDownload('3', time)
      ..queueDownload('1', time)
      ..queueDownload('2', time.subtract(const Duration(days: 1)));
    final order = <String>[];
    for (var i = 0; i < 3; i++) {
      final isbn = database.nextDownload()!;
      order.add(isbn);
      database.failDownload(isbn, DownloadProblem.failed);
    }
    expect(order, ['3', '1', '2']);
  });

  test('leaves nothing of an account that is removed', () {
    final database = open()
      ..writeAccount((id: '1', email: 'a@b.test'))
      ..writeLibrary([book], time)
      ..writeWishlist([const Book(isbn: '2', title: 'Wished')])
      ..writeColor('https://a.test/1.jpg', 1)
      ..queueDownload('1', time)
      ..finishDownload(
        '1',
        file: '1.m4b',
        bytes: 1,
        tracks: [(duration: Duration.zero, chapterTitle: null)],
      );
    writeTrack(database, '1', 0);
    final bookmark = StoredBookmark(
      id: 'a',
      isbn: '1',
      kind: BookmarkKind.own,
      position: (track: 0, offset: Duration.zero),
      time: null,
      chapterTitle: null,
      note: '',
      createdAt: time,
      changedAt: time,
      isEdited: false,
      isDeleted: false,
    );
    database
      ..writeBookmarks([bookmark])
      ..writeMatches({'1': match}, time)
      ..writeChoice('1', 7, time)
      ..writeSeries(
        4,
        HardcoverSeries(
          id: 4,
          name: 'A Series',
          books: [SeriesEntry(book: match, position: 1)],
        ),
        time,
      )
      ..writeAuthor(const HardcoverAuthor(id: 3, name: 'Ann'), [match], time);
    database
      ..deleteAccount()
      ..writeBookmarks([bookmark])
      // Hardcover can still have been asked.
      ..writeMatches({'1': null}, time);

    final db = sqlite3.open(path);
    addTearDown(db.close);
    for (final row in db.select(
      "SELECT name FROM sqlite_schema WHERE type = 'table'",
    )) {
      expect(db.select('SELECT * FROM ${row['name']}'), isEmpty);
    }
    // Such as the last one of a player that was just stopped.
    writeTrack(database, '1', 0);
    expect(database.readProgress('1'), isNull);
  });
}
