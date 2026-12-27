import 'package:flutter/foundation.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/chapter_view.dart';
import 'package:libroam/model/download_state.dart';
import 'package:libroam/ui/book_actions.dart';
import 'package:libroam/ui/book_row.dart';
import 'package:libroam/ui/bookmarks_page.dart';
import 'package:libroam/ui/chapters_page.dart';
import 'package:libroam/ui/cover.dart';
import 'package:libroam/ui/player_bar.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:libroam/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Of the cover that moves between the library and the page of its book.
String coverTag(String isbn) => 'book-$isbn';

void openBook(
  BuildContext context,
  AppStore store,
  ValueListenable<BookView> book,
) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (context) => BookPage(store, book)));

/// Everything about a book. The rest of it is there before its description.
class BookPage extends StatefulWidget {
  const BookPage(this.store, this.book, {super.key});

  final AppStore store;
  final ValueListenable<BookView> book;

  @override
  State<BookPage> createState() => _BookPageState();
}

class _BookPageState extends State<BookPage> {
  late final _details = widget.store.library.details(widget.book.value.isbn);
  late final _bookmarks = widget.store.bookmarks.open(widget.book.value.isbn);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.book, _details, _bookmarks]),
    builder: (context, _) {
      final book = widget.book.value;
      return Scaffold(
        body: DecoratedBox(
          decoration: coverBackground(book.color),
          child: CustomScrollView(
            slivers: [
              CoverAppBar(book.color),
              SliverToBoxAdapter(
                child: SafeArea(
                  top: false,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: maxContentWidth,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
                        child: _content(context, book, _details.value),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: PlayerBar(widget.store),
      );
    },
  );

  Widget _content(BuildContext context, BookView book, BookDetails? details) {
    final ThemeData(:textTheme, colorScheme: colors) = Theme.of(context);
    final quiet = textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant);
    final facts = [
      if (details?.narrators case final narrators?) 'Narrated by $narrators',
      ?details?.series,
      ?details?.length,
      ?details?.publisher,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: LayoutBuilder(
            builder: (context, constraints) => Cover(
              widget.store.covers,
              book,
              size: constraints.maxWidth.clamp(0, 280),
              heroTag: coverTag(book.isbn),
            ),
          ),
        ),
        const SizedBox(height: 24),
        Semantics(
          header: true,
          child: Text(
            book.title,
            style: textTheme.headlineSmallEmphasized,
            textAlign: TextAlign.center,
          ),
        ),
        if (details?.subtitle case final subtitle?)
          Text(subtitle, style: quiet, textAlign: TextAlign.center),
        if (book.authors.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              book.authors,
              style: textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
          ),
        const SizedBox(height: 24),
        ..._actions(context, book, details?.chapters ?? const []),
        if (facts.isNotEmpty) ...[
          const SizedBox(height: 24),
          for (final fact in facts) Text(fact, style: quiet),
        ],
        if (details?.description case final description?) ...[
          const SizedBox(height: 16),
          Text(description, style: textTheme.bodyLarge),
        ],
      ],
    );
  }

  List<Widget> _actions(
    BuildContext context,
    BookView book,
    List<ChapterView> chapters,
  ) {
    final BookView(:isbn, :download, :progress) = book;
    final status = describeDownload(download) ?? progress?.text;
    final hasStarted = progress != null && !progress.isFinished;
    void startDownloading() => startDownload(context, widget.store, isbn);
    return [
      switch (download) {
        NotDownloaded() => _MainButton(
          Icons.download_rounded,
          'Download',
          startDownloading,
        ),
        DownloadFailed() => _MainButton(
          Icons.refresh_rounded,
          'Download again',
          startDownloading,
        ),
        Downloaded() => _MainButton(
          Icons.play_arrow_rounded,
          hasStarted ? 'Resume' : 'Play',
          () => widget.store.play(isbn),
        ),
        DownloadWaiting() || Downloading() => _MainButton(
          Icons.close_rounded,
          'Cancel download',
          () => widget.store.removeDownload(isbn),
          isTonal: true,
        ),
      },
      if (download case DownloadWaiting() || Downloading())
        ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.only(top: 16),
            child: LinearProgressIndicator(
              value: switch (download) {
                Downloading(:final percent) => percent / 100,
                _ => 0,
              },
            ),
          ),
        )
      else if (progress case BookProgress(:final percent?) when hasStarted)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: ListeningProgress(percent),
        ),
      if (status != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(status, textAlign: TextAlign.center),
        ),
      const SizedBox(height: 8),
      if (chapters.length > 1)
        TextButton.icon(
          onPressed: () => _openChapters(context, book, chapters),
          icon: const Icon(Icons.list_rounded),
          label: Text('${chapters.length} chapters'),
        ),
      if (_bookmarks.value case final bookmarks? when bookmarks.isNotEmpty)
        TextButton.icon(
          onPressed: () => openBookmarks(context, widget.store, isbn),
          icon: const Icon(Icons.bookmarks_outlined),
          label: Text(
            bookmarks.length == 1
                ? '1 bookmark'
                : '${bookmarks.length} bookmarks',
          ),
        ),
      TextButton(
        onPressed: () => widget.store.library.setFinished(
          isbn,
          isFinished: !(progress?.isFinished ?? false),
        ),
        child: Text(
          progress?.isFinished ?? false
              ? 'Mark as not finished'
              : 'Mark as finished',
        ),
      ),
      if (download is Downloaded)
        TextButton(
          onPressed: () => confirmRemoveDownload(context, widget.store, isbn),
          child: const Text('Remove download'),
        ),
    ];
  }

  void _openChapters(
    BuildContext context,
    BookView book,
    List<ChapterView> chapters,
  ) {
    final state = widget.store.playback.state.value;
    openChapters(
      context,
      chapters,
      current: state?.isbn == book.isbn
          ? chapterAt(chapters, state!.positionAt(DateTime.now()))
          : null,
      onChosen: (start) => widget.store.playFrom(book.isbn, start),
    );
  }
}

class _MainButton extends StatelessWidget {
  const _MainButton(
    this.icon,
    this.label,
    this.onPressed, {
    this.isTonal = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool isTonal;

  @override
  Widget build(BuildContext context) {
    const style = ButtonStyle(sizeVariant: ButtonSizeVariant.medium);
    return isTonal
        ? FilledButton.tonalIcon(
            style: style,
            onPressed: onPressed,
            icon: Icon(icon),
            label: Text(label),
          )
        : FilledButton.icon(
            style: style,
            onPressed: onPressed,
            icon: Icon(icon),
            label: Text(label),
          );
  }
}
