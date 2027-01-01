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
