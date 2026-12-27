import 'package:html/parser.dart';
import 'package:libroam/engine/database/database.dart';
import 'package:libroam/engine/library/groups.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/chapter_view.dart';
import 'package:libroam/model/download_state.dart';
import 'package:libroam/model/fold.dart';
import 'package:libroam/model/group_view.dart';
import 'package:libroam/model/length.dart';
import 'package:libroam/model/settings.dart';

/// A book hasn't been started before this.
const _start = Duration(seconds: 1);

/// [percent] is how much of it is downloaded, if it is being downloaded now.
BookView bookView(StoredBook book, {required int? percent}) => BookView(
  isbn: book.isbn,
  title: book.title,
  authors: book.authors.join(', '),
  authorNames: book.authors,
  searchText: _searchText(book),
  coverUrl: book.coverUrl,
  color: book.color,
  progress: progressView(book),
  isArchived: book.isArchived,
  download: switch (book.download) {
    null => const NotDownloaded(),
    final download => switch (download.status) {
      DownloadStatus.done => const Downloaded(),
      DownloadStatus.failed => DownloadFailed(
        download.problem ?? DownloadProblem.failed,
      ),
      DownloadStatus.queued when percent != null => Downloading(percent),
      DownloadStatus.queued => const DownloadWaiting(),
    },
  },
);

String _searchText(StoredBook book) => {
  for (final text in [
    book.title,
    ?book.subtitle,
    ...book.authors,
    ...book.narrators,
    ?book.series,
  ])
    fold(text),
  // Finds `J. R. R. Tolkien` with `jrr`.
  for (final author in book.authors) groupKey(GroupKind.author, author),
}.join(' ');

BookProgress? progressView(StoredBook book) {
  final progress = book.progress;
  if (progress == null) return null;
  if (progress.isFinished) {
    return const BookProgress(percent: 100, text: 'Finished', isFinished: true);
  }
  final time = progress.time;
  final duration = progress.duration ?? book.duration;
  if (time == null || duration == null || duration <= Duration.zero) {
    // The tracks aren't known before the book is downloaded.
    final hasStarted =
        progress.position.track > 0 || progress.position.offset >= _start;
    return hasStarted ? const BookProgress(text: 'Started') : null;
  }
  if (time < _start) return null;
  final left = duration - time;
  return BookProgress(
    // Not full before it is finished.
    percent: (time.inMilliseconds * 100 ~/ duration.inMilliseconds).clamp(
      0,
      99,
    ),
    text:
        '${formatLength(left.isNegative ? Duration.zero : atSpeed(left, book.speed))} left',
  );
}

/// The chapters of a downloaded book. Many books only have numbered tracks.
List<ChapterView> chapterViews(List<StoredTrack> tracks) {
  var start = Duration.zero;
  final chapters = <ChapterView>[];
  for (final (index, track) in tracks.indexed) {
    chapters.add(
      ChapterView(
        title: track.chapterTitle ?? 'Track ${index + 1}',
        start: start,
      ),
    );
    start += track.duration;
  }
  return chapters;
}

BookDetails bookDetails(
  String isbn,
  StoredDetails details,
  List<StoredTrack> tracks,
) => BookDetails(
  isbn: isbn,
  chapters: chapterViews(tracks),
  subtitle: details.subtitle,
  narrators: details.narrators.isEmpty ? null : details.narrators.join(', '),
  series: switch ((details.series, details.seriesNumber)) {
    (null, _) => null,
    (final series?, null) => series,
    (final series?, final number?) => '$series, book ${formatNumber(number)}',
  },
  seriesName: details.series,
  length: switch (details.duration) {
    final duration? => formatLength(duration),
    null => null,
  },
  publisher: switch ((details.publisher, details.publishedAt?.year)) {
    (null, null) => null,
    (final publisher?, final year?) => '$publisher, $year',
    (final publisher, final year) => publisher ?? '$year',
  },
  description: switch (plainText(details.description ?? '')) {
    '' => null,
    final text => text,
  },
);

/// The text of HTML, with an empty line between paragraphs.
String plainText(String html) {
  final withBreaks = html
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAllMapped(
        RegExp('<br ?/?>|</(p|div|li|h[1-6]|ul|ol)>', caseSensitive: false),
        // One that text can't have, since a parser drops others.
        (match) => match[1] == null ? '\n' : '\n\n',
      );
  final text = parseFragment(withBreaks).text ?? '';
  return text
      .split('\n')
      .map((line) => line.trim())
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}
