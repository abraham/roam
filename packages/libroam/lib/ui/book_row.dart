import 'package:flutter/foundation.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/download_state.dart';
import 'package:material_ui/material_ui.dart';

class BookRow extends StatelessWidget {
  const BookRow(
    this.book, {
    required this.onPlay,
    required this.onDownload,
    super.key,
  });

  final ValueListenable<BookView> book;
  final void Function(String isbn) onPlay;
  final void Function(String isbn) onDownload;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: book,
    builder: (context, book, _) {
      final BookView(:isbn, :title, :authors, :download) = book;
      void play() => onPlay(isbn);
      void startDownload() => onDownload(isbn);
      return ListTile(
        title: Text(title),
        subtitle: Text(
          [if (authors.isNotEmpty) authors, ?_describe(download)].join('\n'),
        ),
        onTap: download is Downloaded ? play : null,
        trailing: switch (download) {
          NotDownloaded() => IconButton(
            icon: const Icon(Icons.download),
            tooltip: 'Download $title',
            onPressed: startDownload,
          ),
          DownloadFailed() => IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Download $title again',
            onPressed: startDownload,
          ),
          Downloaded() => IconButton(
            icon: const Icon(Icons.play_arrow),
            tooltip: 'Play $title',
            onPressed: play,
          ),
          DownloadWaiting() => const _Progress(null),
          Downloading(:final percent) => _Progress(percent),
        },
      );
    },
  );

  static String? _describe(DownloadState download) => switch (download) {
    NotDownloaded() || Downloaded() => null,
    DownloadWaiting() => 'Waiting to download',
    Downloading(:final percent) => 'Downloading, $percent%',
    DownloadFailed(:final problem) => switch (problem) {
      DownloadProblem.signedOut => 'Sign in to download this book',
      DownloadProblem.noM4b => "This book can't be downloaded by LibroAM yet",
      DownloadProblem.noSpace => 'Not enough space to download this book',
      DownloadProblem.failed => 'The download failed',
    },
  };
}

/// As large as a button. The text of the row says the same to screen readers.
class _Progress extends StatelessWidget {
  const _Progress(this.percent);

  final int? percent;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: 48,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: CircularProgressIndicator(
          strokeWidth: 3,
          // One that spins would redraw for as long as there is no network.
          value: (percent ?? 0) / 100,
          backgroundColor: Theme.of(context)
              .colorScheme
              .surfaceContainerHighest,
        ),
      ),
    ),
  );
}
