import 'package:libroam/model/book_view.dart';

/// Sent from the UI isolate to the engine isolate.
sealed class Command {
  const Command();
}

/// Asks for the books to show. Every request has a higher [viewId] than the one
/// before, and events for earlier ones are ignored.
final class OpenLibrary extends Command {
  const OpenLibrary(this.viewId);

  final int viewId;
}

/// Sent from the engine isolate to the UI isolate.
sealed class EngineEvent {
  const EngineEvent();
}

/// Answers [OpenLibrary].
final class LibraryLoaded extends EngineEvent {
  const LibraryLoaded(this.viewId, this.books);

  final int viewId;

  /// In the order to show them.
  final List<BookView> books;
}

/// The engine can't start, or stopped. It does nothing until it is restarted.
final class EngineFailed extends EngineEvent {
  const EngineFailed(this.reason);

  /// The kind of error, without anything private.
  final String reason;
}
