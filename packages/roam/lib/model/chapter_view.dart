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
