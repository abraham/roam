import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/engine/database/database.dart';
import 'package:libroam/model/load_problem.dart';
import 'package:librofm/librofm.dart';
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

  AppDatabase open() {
    final database = AppDatabase.open(path);
    addTearDown(database.close);
    return database;
  }

  test('keeps everything when it is opened again', () {
    AppDatabase.open(path)
      ..writeAccount((id: '1', email: 'a@b.test'))
      ..writeLibrary([book], time)
      ..writePosition(
        '1',
        (track: 2, offset: Duration.zero),
        (time: const Duration(minutes: 9), duration: null, listenedAt: time),
      )
      ..close();
    final database = open();
    expect(database.readAccount()?.id, '1');
    expect(database.readBooks().single.authors, ['A', 'B']);
    expect(database.readBooks().single.progress?.listenedAt, time);
    expect(database.readPosition('1')?.track, 2);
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
    expect(database.readPosition('1')?.track, 2);
    // Without its tracks, the time isn't known. The position stays anyway.
    expect(second.progress, isNull);
    expect(database.readPosition('2')?.track, 3);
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

  test('leaves nothing of an account that is removed', () {
    final database = open()
      ..writeAccount((id: '1', email: 'a@b.test'))
      ..writeLibrary([book], time)
      ..writeColor('https://a.test/1.jpg', 1)
      ..queueDownload('1', time)
      ..finishDownload(
        '1',
        file: '1.m4b',
        tracks: [(duration: Duration.zero, chapterTitle: null)],
      )
      ..writePosition(
        '1',
        (track: 0, offset: Duration.zero),
        (time: Duration.zero, duration: null, listenedAt: time),
      )
      ..deleteAccount();

    final db = sqlite3.open(path);
    addTearDown(db.close);
    for (final row in db.select(
      "SELECT name FROM sqlite_schema WHERE type = 'table'",
    )) {
      expect(db.select('SELECT * FROM ${row['name']}'), isEmpty);
    }
    // Such as the last one of a player that was just stopped.
    database.writePosition(
      '1',
      (track: 0, offset: Duration.zero),
      (time: Duration.zero, duration: null, listenedAt: time),
    );
    expect(database.readPosition('1'), isNull);
  });
}
