import 'package:dio/dio.dart';

import 'api.dart';
import 'book.dart';
import 'config.dart';
import 'exceptions.dart';
import 'json.dart';

/// A book that Libro.fm knows, whoever has it.
final class StoreBook {
  const StoreBook(
    this.book, {
    required this.page,
    this.canBuy = false,
    this.canPreorder = false,
  });

  /// Without a [Book.state].
  final Book book;

  /// Where to buy it, for the browser.
  final Uri page;
  final bool canBuy;

  /// Whether it isn't out yet, but can be bought already.
  final bool canPreorder;

  Object get _values => (book, page, canBuy, canPreorder);

  @override
  bool operator ==(Object other) =>
      other is StoreBook && _values == other._values;

  @override
  int get hashCode => _values.hashCode;

  @override
  String toString() =>
      'StoreBook($book, canBuy: $canBuy, canPreorder: $canPreorder)';
}

/// What Libro.fm sells. Needs no account, and doesn't say which listener is asking.
class LibroFmStore {
  LibroFmStore(Dio dio, {required LibroFmConfig config})
    : _api = Api(dio, config);

  final Api _api;

  /// Where people go, also if requests go to a proxy.
  static const _site = 'libro.fm';

  /// The audiobook with this ISBN, or null if Libro.fm doesn't have it.
  Future<StoreBook?> book(String isbn, {CancelToken? cancelToken}) async {
    final Json json;
    try {
      json = await _api.send(
        'GET',
        '/api/v12/explore/audiobook_details/${Uri.encodeComponent(isbn)}',
        cancelToken: cancelToken,
      );
    } on LibroFmServerException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
    final data = json.object('data');
    final purchase = data.optionalObject('purchase_info') ?? const {};
    final book = Book.fromJson(data.object('audiobook'));
    return StoreBook(
      book,
      page: Uri.https(_site, '/audiobooks/${book.isbn}'),
      canBuy: purchase.optionalBool('purchase_available') ?? false,
      canPreorder: purchase.optionalBool('preorder_available') ?? false,
    );
  }

  /// The page that looks for [text] in the store, for the browser.
  static Uri searchPage(String text) =>
      Uri.https(_site, '/search', {'q': text});
}
