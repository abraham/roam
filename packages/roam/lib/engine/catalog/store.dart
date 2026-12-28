import 'package:collection/collection.dart';
import 'package:dio/dio.dart';
import 'package:hardcover/hardcover.dart';
import 'package:librofm/librofm.dart';
import 'package:roam/engine/accounts/accounts.dart' show Accounts;
import 'package:roam/engine/catalog/match.dart';
import 'package:roam/engine/database/database.dart';
import 'package:roam/model/store_link.dart';

/// Finds the books that the listener doesn't have in the store of Libro.fm.
final class Store {
  Store(Dio dio, {required this._database})
    : _store = LibroFmStore(dio, config: Accounts.config);

  /// Popular books can have more than 20 audiobooks, with the most popular ones first. The
  /// others are mostly translations and CDs.
  static const _maxAsked = 12;
  static const _atOnce = 4;

  final AppDatabase _database;
  final LibroFmStore _store;

  /// What was found since the app was started, by the ID of Hardcover. Prices and what can
  /// be bought change, so this isn't saved.
  final _found = <int, StoreLink?>{};

  /// Null if Libro.fm doesn't seem to have it. Not all ISBNs are known, so it still can.
  Future<StoreLink?> find(int bookId) async {
    if (_found.containsKey(bookId)) return _found[bookId];
    final book = _database.readCatalogBook(bookId);
    if (book == null) return null;
    return _found[bookId] = await _find(book);
  }

  Future<StoreLink?> _find(HardcoverBook book) async {
    StoreBook? similar;
    for (final isbns in book.audioIsbns.take(_maxAsked).slices(_atOnce)) {
      final found = await Future.wait(isbns.map(_store.book));
      for (final other in found.nonNulls) {
        if (!other.canBuy && !other.canPreorder) continue;
        final Book(:title, :subtitle, :authors) = other.book;
        // Some ISBNs are at another book by mistake.
        if (!hasSameAuthor(authors, book)) continue;
        final isSame =
            matchBook(
              title: title,
              subtitle: subtitle,
              authors: authors,
              byIsbn: null,
              candidates: [book],
            ) !=
            null;
        if (isSame) return _link(other);
        similar ??= other;
      }
    }
    // Such as a translation, or the title in another country.
    return similar == null
        ? null
        : _link(similar, otherTitle: similar.book.title);
  }

  static StoreLink _link(StoreBook book, {String? otherTitle}) => StoreLink(
    '${book.page}',
    isPreorder: !book.canBuy,
    otherTitle: otherTitle,
  );
}
