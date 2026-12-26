import 'package:libroam/engine/library/library.dart';
import 'package:libroam/model/messages.dart';

/// Passes each command to the domain that handles it.
final class Engine {
  Engine(void Function(EngineEvent) emit) : _library = Library(emit);

  final Library _library;

  void handle(Command command) {
    switch (command) {
      case OpenLibrary(:final viewId):
        _library.open(viewId);
    }
  }
}
