import 'package:html/parser.dart';
import 'package:libroam/engine/database/database.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/download_state.dart';
import 'package:libroam/model/length.dart';

/// Less than this is left of a finished book.
const _finished = Duration(seconds: 1);

/// [percent] is how much of it is downloaded, if it is being downloaded now.
BookView bookView(StoredBook book, {required int? percent}) => BookView(
  isbn: book.isbn,
  title: book.title,
  authors: book.authors.join(', '),
  coverUrl: book.coverUrl,
  color: book.color,
  progress: _progress(book),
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

BookProgress? _progress(StoredBook book) {
  final progress = book.progress;
  final duration = progress?.duration ?? book.duration;
  if (progress == null || duration == null || duration <= Duration.zero) {
    return null;
  }
  if (progress.time < const Duration(seconds: 1)) return null;
  final left = duration - progress.time;
  if (left < _finished) {
    return const BookProgress(percent: 100, text: 'Finished', isFinished: true);
  }
  return BookProgress(
    // Not full before it is finished.
    percent: (progress.time.inMilliseconds * 100 ~/ duration.inMilliseconds)
        .clamp(0, 99),
    text: '${formatLength(left)} left',
  );
}

BookDetails bookDetails(String isbn, StoredDetails details) => BookDetails(
  isbn: isbn,
  subtitle: details.subtitle,
  narrators: details.narrators.isEmpty ? null : details.narrators.join(', '),
  series: switch ((details.series, details.seriesNumber)) {
    (null, _) => null,
    (final series?, null) => series,
    (final series?, final number?) => '$series, book ${_number(number)}',
  },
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

/// The database has every number as a real one.
String _number(num number) =>
    number == number.roundToDouble() ? '${number.round()}' : '$number';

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
