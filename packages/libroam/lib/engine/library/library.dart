import 'package:libroam/model/messages.dart';

/// The listener's books. There are none until an account can be added.
final class Library {
  Library(this._emit);

  final void Function(EngineEvent) _emit;

  void open(int viewId) => _emit(LibraryLoaded(viewId, const []));
}
