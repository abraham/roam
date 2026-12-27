part of 'database.dart';

/// What the listener chose, for all books and for one.
extension SettingTables on AppDatabase {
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
}
