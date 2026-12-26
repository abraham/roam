import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/engine/database/database.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory folder;
  late String path;

  setUp(() {
    folder = Directory.systemTemp.createTempSync();
    path = '${folder.path}/test.db';
  });
  tearDown(() => folder.deleteSync(recursive: true));

  const book = (isbn: '1', title: 'One', authors: ['A', 'B']);

  test('keeps everything when it is opened again', () {
    AppDatabase.open(path)
      ..writeAccount((id: '1', email: 'a@b.test'))
      ..writeLibrary([book])
      ..writePosition('1', (track: 2, offset: Duration.zero), DateTime.now())
      ..close();
    final database = AppDatabase.open(path);
    addTearDown(database.close);
    expect(database.readAccount()?.id, '1');
    expect(database.readBooks().single.authors, ['A', 'B']);
    expect(database.readPosition('1')?.track, 2);
  });

  test('is not touched when it is from a newer version', () {
    AppDatabase.open(path)
      ..writeLibrary([book])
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
    final database = AppDatabase.open(path);
    addTearDown(database.close);
    database.writeLibrary([book]);
    const other = (isbn: '2', title: 'Two', authors: ['A']);
    expect(
      // The same author twice in the same place.
      () => database.writeLibrary([other, book, book]),
      throwsA(isA<SqliteException>()),
    );
    expect(database.readBooks().map((book) => book.isbn), ['1']);
  });

  test('never gives the books to another account', () {
    final database = AppDatabase.open(path);
    addTearDown(database.close);
    database
      ..writeAccount((id: '1', email: 'a@b.test'))
      ..writeAccount((id: '2', email: 'c@d.test'));
    expect(database.readAccount(), (id: '1', email: 'a@b.test'));
  });
}
