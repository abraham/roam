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

  @override
  String toString() =>
      'ListeningPosition(trackIndex: $trackIndex, offset: $offset)';
}

/// A position to send to Libro.fm, which ignores it when the book's
/// `BookState.changedAt` is later than [changedAt].
final class PositionUpdate {
  const PositionUpdate({
    required this.isbn,
    required this.position,
    required this.listenedAt,
    required this.isHidden,
    this.isFinished,
    DateTime? changedAt,
  }) : changedAt = changedAt ?? listenedAt;

  final String isbn;
  final ListeningPosition position;

  /// When the listener was there, not when it is sent.
  final DateTime listenedAt;

  /// When the listener changed any of this, if that isn't [listenedAt].
  final DateTime changedAt;

  /// Whether to archive the book. Has to be its current `BookState.isHidden` to change
  /// nothing, since Libro.fm stores it along with the position.
  final bool isHidden;

  /// Whether to mark the book as finished or unfinished. Null changes nothing.
  final bool? isFinished;

  Object get _values =>
      (isbn, position, listenedAt, changedAt, isHidden, isFinished);

  @override
  bool operator ==(Object other) =>
      other is PositionUpdate && _values == other._values;

  @override
  int get hashCode => _values.hashCode;

  @override
  String toString() =>
      'PositionUpdate($isbn, position: $position, listenedAt: $listenedAt, '
      'changedAt: $changedAt, isHidden: $isHidden, isFinished: $isFinished)';
}
