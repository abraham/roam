import 'dart:convert';

import 'package:hardcover/hardcover.dart';
import 'package:librofm/librofm.dart';
import 'package:roam/engine/database/stored.dart';
import 'package:roam/model/download_state.dart';
import 'package:roam/model/load_problem.dart';
import 'package:roam/model/settings.dart';
import 'package:sqlite3/sqlite3.dart';

export 'package:roam/engine/database/stored.dart';

part 'accounts.dart';
part 'bookmarks.dart';
part 'books.dart';
part 'catalog.dart';
part 'columns.dart';
part 'covers.dart';
part 'downloads.dart';
part 'migrations.dart';
part 'positions.dart';
part 'settings.dart';
part 'wishlist.dart';

/// What the app knows, and the only place that has it.
///
/// Some of it exists nowhere else, so nothing here deletes it to recover from an
/// error. Never holds tokens.
///
/// This opens it. The other files read and write it, one for each topic.
final class AppDatabase {
  AppDatabase._(this._db);

  factory AppDatabase.open(String path) => _migrate(sqlite3.open(path));

  factory AppDatabase.inMemory() => _migrate(sqlite3.openInMemory());

  /// Each one leads to the next version. Only add to these, since devices have
  /// run the ones before.
  static const migrations = _migrations;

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
}
