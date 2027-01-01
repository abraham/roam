/// Where a chapter starts, or a track of a book without chapter titles.
final class ChapterView {
  const ChapterView({required this.title, required this.start});

  final String title;

  /// As time in the file.
  final Duration start;
}

/// The index of the chapter at [position], or null without chapters.
int? chapterAt(List<ChapterView> chapters, Duration position) {
  final index = chapters.lastIndexWhere((c) => c.start <= position);
  return index < 0 ? null : index;
}

/// From when to when the chapter at [index] goes, as time in the file. That is the whole
/// file without chapters. The end of the last one is null while the [duration] of the file
/// isn't known.
({Duration start, Duration? end}) chapterRange(
  List<ChapterView> chapters,
  int? index,
  Duration? duration,
) {
  if (index == null) return (start: Duration.zero, end: duration);
  final start = chapters[index].start;
  final next = index + 1 < chapters.length ? chapters[index + 1].start : null;
  // The file can be shorter than its chapters.
  final end = switch ((next, duration)) {
    (final next?, final duration?) => next < duration ? next : duration,
    _ => next ?? duration,
  };
  return (start: start, end: end != null && end < start ? start : end);
}
