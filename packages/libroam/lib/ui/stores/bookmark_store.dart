import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:libroam/model/bookmark_view.dart';
import 'package:libroam/model/messages.dart';

/// The bookmarks of the books that were opened.
final class BookmarkStore {
  BookmarkStore(this._send);

  final void Function(Command) _send;
  final _books = <String, ValueNotifier<List<BookmarkView>?>>{};

  /// New bookmarks that the engine hasn't saved yet, by ID.
  final _waiting = <String, Completer<BookmarkView?>>{};
  static final _random = Random.secure();

  /// Asks for the bookmarks of a book. Null until they are there.
  ValueListenable<List<BookmarkView>?> open(String isbn) {
    _send(OpenBookmarks(isbn));
    return _books.putIfAbsent(isbn, () => ValueNotifier(null));
  }

  void show(BookmarksLoaded event) {
    _books[event.isbn]?.value = event.bookmarks;
    for (final bookmark in event.bookmarks) {
      _waiting.remove(bookmark.id)?.complete(bookmark);
    }
  }

  /// Completes once the bookmark is saved, or with null if that isn't possible.
  Future<BookmarkView?> add(String isbn, Duration position) {
    final id = _newId();
    final completer = _waiting[id] = Completer();
    _send(AddBookmark(id, isbn, position));
    return completer.future;
  }

  void failToAdd(BookmarkNotSaved event) =>
      _waiting.remove(event.id)?.complete(null);

  void edit(String id, String note) => _send(EditBookmark(id, note.trim()));

  void delete(String id) => _send(DeleteBookmark(id));

  /// The engine failed, and won't answer anymore.
  void fail() {
    for (final completer in _waiting.values) {
      completer.complete(null);
    }
    _waiting.clear();
  }

  /// The account is gone, and everything with it.
  void clear() {
    for (final book in _books.values) {
      book.value = null;
    }
  }

  /// A random UUID, which is what Libro.fm uses too.
  static String _newId() {
    final bytes = [for (var i = 0; i < 16; i++) _random.nextInt(256)];
    bytes[6] = bytes[6] & 0x0f | 0x40;
    bytes[8] = bytes[8] & 0x3f | 0x80;
    final hex = [
      for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0'),
    ].join();
    return [
      hex.substring(0, 8),
      hex.substring(8, 12),
      hex.substring(12, 16),
      hex.substring(16, 20),
      hex.substring(20),
    ].join('-');
  }
}
