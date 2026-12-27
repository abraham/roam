import 'dart:async';
import 'dart:math';

import 'package:libroam/model/bookmark_view.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/model/remote_data.dart';
import 'package:libroam/ui/stores/questions.dart';

/// The bookmarks of the books that were opened.
final class BookmarkStore {
  BookmarkStore(this._send);

  final void Function(Command) _send;

  /// The bookmarks of each book, by ISBN.
  late final books = Questions<String, List<BookmarkView>>(
    (isbn) => _send(OpenBookmarks(isbn)),
  );

  /// New bookmarks that the engine hasn't saved yet, by ID.
  final _waiting = <String, Completer<BookmarkView?>>{};
  static final _random = Random.secure();

  void show(BookmarksLoaded event) {
    books.answer(event.isbn, event.bookmarks);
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

  void failToAdd(String id) => _waiting.remove(id)?.complete(null);

  void edit(String id, String note) => _send(EditBookmark(id, note.trim()));

  void delete(String id) => _send(DeleteBookmark(id));

  /// The engine failed, and won't answer anymore.
  void fail(EngineProblem problem) {
    books.failAll(problem);
    for (final completer in _waiting.values) {
      completer.complete(null);
    }
    _waiting.clear();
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
