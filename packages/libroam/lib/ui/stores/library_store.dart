import 'package:flutter/foundation.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/model/remote_data.dart';

typedef LibraryState = RemoteData<List<BookView>, EngineFailed>;

/// The books in the library.
final class LibraryStore {
  LibraryStore(this._send);

  final void Function(Command) _send;
  final _state = ValueNotifier<LibraryState>(const Initial());
  var _viewId = 0;

  ValueListenable<LibraryState> get state => _state;

  void open() {
    _state.value = const Pending();
    _send(OpenLibrary(++_viewId));
  }

  void show(LibraryLoaded event) {
    if (event.viewId == _viewId) _state.value = Success(event.books);
  }

  void fail(EngineFailed event) => _state.value = Failure(event);
}
