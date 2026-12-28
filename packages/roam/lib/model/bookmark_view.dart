/// A place in a book that the listener can return to.
final class BookmarkView {
  const BookmarkView({
    required this.id,
    required this.chapter,
    required this.offset,
    required this.createdAt,
    this.time,
    this.note = '',
    this.isSleepStop = false,
  });

  final String id;

  /// The title of the chapter, or such as `Track 7`.
  final String chapter;

  /// The time since the start of the chapter.
  final Duration offset;

  /// As time in the file. Null if that isn't known, since the book was never
  /// downloaded, or has other audio now.
  final Duration? time;
  final DateTime createdAt;

  /// Empty if there is none.
  final String note;

  /// Where the sleep timer paused, instead of a place that the listener chose.
  final bool isSleepStop;

  Object get _values =>
      (id, chapter, offset, time, createdAt, note, isSleepStop);

  @override
  bool operator ==(Object other) =>
      other is BookmarkView && _values == other._values;

  @override
  int get hashCode => _values.hashCode;
}
