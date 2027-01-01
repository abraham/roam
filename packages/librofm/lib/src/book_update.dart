import 'book.dart';
import 'exceptions.dart';
import 'listening_position.dart';

/// A change to a book in the library: where the listener is, or whether it is finished or
/// archived.
///
/// Libro.fm ignores it when the book's [BookState.changedAt] is later than [changedAt].
final class BookUpdate {
  /// Everything that Libro.fm saves, for apps that keep the state of books themselves.
  /// [BookUpdate.of] is easier and safer otherwise.
  const BookUpdate({
    required this.isbn,
    required this.position,
    required this.listenedAt,
    required this.isArchived,
    this.isFinished,
    DateTime? changedAt,
  }) : changedAt = changedAt ?? listenedAt;

  /// Changes only what is given, which the listener did at [at].
  ///
  /// Libro.fm always saves a position, and whether the book is archived. What isn't given
  /// is sent as it is in [state], so an old one would undo what the listener did on
  /// another device since. Get a new one from `LibroFmClient.bookState` right before.
  /// Without it, this uses [Book.state].
  ///
  /// Without a [position], this isn't listening, so [BookState.listenedAt] stays. A book
  /// that was never played gets a position at its start.
  ///
  /// Throws a [LibroFmFormatException] if Libro.fm didn't say whether the book is archived,
  /// unless [isArchived] is given. Guessing could bring back a book that the listener
  /// archived.
  factory BookUpdate.of(
    Book book, {
    required DateTime at,
    BookState? state,
    ListeningPosition? position,
    bool? isFinished,
    bool? isArchived,
  }) {
    final now = state ?? book.state;
    return BookUpdate(
      isbn: book.isbn,
      position:
          position ??
          now?.position ??
          const ListeningPosition(trackIndex: 0, offset: Duration.zero),
      listenedAt: position == null ? now?.listenedAt ?? at : at,
      changedAt: at,
      isArchived:
          isArchived ??
          now?.isArchived ??
          (throw LibroFmFormatException(
            'it does not say whether ${book.isbn} is archived',
          )),
      isFinished: isFinished,
    );
  }

  final String isbn;
  final ListeningPosition position;

  /// When the listener was there, not when it is sent.
  final DateTime listenedAt;

  /// When the listener changed any of this, if that isn't [listenedAt].
  final DateTime changedAt;

  /// Whether to archive the book. Has to be its current [BookState.isArchived] to change
  /// nothing, since Libro.fm stores it along with the position. Don't guess if that is
  /// null.
  final bool isArchived;

  /// Whether to mark the book as finished or unfinished. Null changes nothing.
  final bool? isFinished;

  Object get _values =>
      (isbn, position, listenedAt, changedAt, isArchived, isFinished);

  @override
  bool operator ==(Object other) =>
      other is BookUpdate && _values == other._values;

  @override
  int get hashCode => _values.hashCode;

  @override
  String toString() =>
      'BookUpdate($isbn, position: $position, listenedAt: $listenedAt, '
      'changedAt: $changedAt, isArchived: $isArchived, isFinished: $isFinished)';
}
