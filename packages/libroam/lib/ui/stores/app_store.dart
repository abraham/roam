import 'package:libroam/model/messages.dart';
import 'package:libroam/ui/stores/library_store.dart';

/// Everything that the UI shows.
///
/// Each store has one part of it, and knows nothing about the others. This tells
/// them what the engine sent.
final class AppStore {
  AppStore(void Function(Command) send, {required this._restartEngine})
    : library = LibraryStore(send);

  final void Function() _restartEngine;
  final LibraryStore library;

  /// Asks for what is shown first.
  void start() => library.open();

  /// Starts the engine again after it failed.
  void restart() {
    _restartEngine();
    start();
  }

  void handle(EngineEvent event) {
    switch (event) {
      case LibraryLoaded():
        library.show(event);
      case EngineFailed():
        library.fail(event);
    }
  }
}
