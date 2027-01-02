part of 'database.dart';

/// Whose books these are.
extension AccountTables on AppDatabase {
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
    _deleteCatalog();
    for (final table in const [
      'catalog_choices',
      'bookmarks',
      'positions',
      'tracks',
      'downloads',
      'book_authors',
      'book_narrators',
      'book_genres',
      'books',
      'covers',
      'wishlist',
      'refreshes',
      'account',
    ]) {
      _db.execute('DELETE FROM $table');
    }
  });
}
