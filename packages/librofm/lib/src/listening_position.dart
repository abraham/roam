/// A place in a book, in the way Libro.fm stores it.
final class ListeningPosition {
  const ListeningPosition({required this.trackIndex, required this.offset});

  /// Counts from zero in the order of `DownloadManifest.tracks`.
  ///
  /// Can be beyond the last track, when Libro.fm replaced the audio since.
  final int trackIndex;

  /// The time since the start of the track.
  final Duration offset;

  Object get _values => (trackIndex, offset);

  @override
  bool operator ==(Object other) =>
      other is ListeningPosition && _values == other._values;

  @override
  int get hashCode => _values.hashCode;
}

/// A position to send to Libro.fm, which ignores it when the book's
/// `BookState.changedAt` is later than [listenedAt].
final class PositionUpdate {
  const PositionUpdate({
    required this.isbn,
    required this.position,
    required this.listenedAt,
    required this.isHidden,
    this.isFinished,
  });

  final String isbn;
  final ListeningPosition position;

  /// When the listener was there, not when it is sent.
  final DateTime listenedAt;

  /// Has to be the book's current `BookState.isHidden`, since Libro.fm stores
  /// it along with the position.
  final bool isHidden;

  /// Whether to mark the book as finished or unfinished. Null changes nothing.
  final bool? isFinished;

  Object get _values => (isbn, position, listenedAt, isHidden, isFinished);

  @override
  bool operator ==(Object other) =>
      other is PositionUpdate && _values == other._values;

  @override
  int get hashCode => _values.hashCode;
}
