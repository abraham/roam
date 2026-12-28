import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/bookmark_view.dart';
import 'package:libroam/model/chapter_view.dart';
import 'package:libroam/model/download_state.dart';
import 'package:libroam/model/group_view.dart';
import 'package:libroam/model/remote_data.dart';
import 'package:libroam/ui/book_actions.dart';
import 'package:libroam/ui/book_row.dart';
import 'package:libroam/ui/bookmarks_page.dart';
import 'package:libroam/ui/chapters_page.dart';
import 'package:libroam/ui/cover.dart';
import 'package:libroam/ui/group_chip.dart';
import 'package:libroam/ui/loading.dart';
import 'package:libroam/ui/player_bar.dart';
import 'package:libroam/ui/start_builder.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:libroam/ui/theme.dart';
import 'package:libroam/ui/time.dart';
import 'package:material_ui/material_ui.dart';

/// Of the cover that moves between the library and the page of its book.
String coverTag(String isbn) => 'book-$isbn';

/// [heroTag] is the one of the cover that was tapped, since a page can have the same
/// book twice.
void openBook(
  BuildContext context,
  AppStore store,
  ValueListenable<BookView> book, {
  String? heroTag,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (context) => BookPage(store, book, heroTag: heroTag),
  ),
);

/// Everything about a book. The rest of it is there before its description.
class BookPage extends StatefulWidget {
  const BookPage(this.store, this.book, {this.heroTag, super.key});

  final AppStore store;
  final ValueListenable<BookView> book;
  final String? heroTag;

  @override
  State<BookPage> createState() => _BookPageState();
}

class _BookPageState extends State<BookPage> {
  late final String _isbn = widget.book.value.isbn;
  late final ValueListenable<Loaded<BookDetails>> _details;
  late final ValueListenable<Loaded<List<BookmarkView>>> _bookmarks;

  @override
  void initState() {
    super.initState();
    _details = widget.store.library.details.open(_isbn);
    _bookmarks = widget.store.bookmarks.books.open(_isbn);
  }

  @override
  void dispose() {
    widget.store.library.details.close(_isbn);
    widget.store.bookmarks.books.close(_isbn);
    super.dispose();
  }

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
                        child: _content(
                          context,
                          book,
                          _details.value.dataOrNull,
                        ),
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
      ?details?.length,
      if (details?.year case final year?) 'Published $year',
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
              heroTag: widget.heroTag ?? coverTag(book.isbn),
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
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final author in book.authorNames)
              GroupChip(widget.store, GroupId.author(author)),
            if (details case BookDetails(:final series?, :final seriesName?))
              GroupChip(
                widget.store,
                GroupId.series(seriesName),
                label: series,
              ),
          ],
        ),
        const SizedBox(height: 16),
        ..._actions(context, book, details),
        if (facts.isNotEmpty) ...[
          const SizedBox(height: 24),
          for (final fact in facts) Text(fact, style: quiet),
        ],
        for (final (title, kind, names) in [
          ('Narrated by', GroupKind.narrator, details?.narrators ?? const []),
          ('Genres', GroupKind.genre, details?.genres ?? const []),
          ('Publisher', GroupKind.publisher, [?details?.publisher]),
        ])
          if (names.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(title, style: quiet),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final name in names)
                  GroupChip(widget.store, GroupId(kind, name)),
              ],
            ),
          ],
        if (details?.description case final description?) ...[
          const SizedBox(height: 16),
          Text(description, style: textTheme.bodyLarge),
        ],
        ...switch (_details.value) {
          Initial() || Pending() => [
            SlowBuilder(
              isPending: true,
              builder: (context, isSlow) => isSlow
                  ? Padding(
                      padding: const EdgeInsets.only(top: 24),
                      child: Text('Loading more about it…', style: quiet),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
          Failure() => [
            const SizedBox(height: 24),
            Text("More about this book couldn't be loaded.", style: quiet),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => widget.store.retry(
                  () => widget.store.library.details.askAgain(_isbn),
                ),
                child: const Text('Try again'),
              ),
            ),
          ],
          Success() => const <Widget>[],
        },
      ],
    );
  }

  List<Widget> _actions(
    BuildContext context,
    BookView book,
    BookDetails? details,
  ) {
    final BookView(:isbn, :download, :progress) = book;
    final chapters = details?.chapters ?? const [];
    final bookmarks = switch (_bookmarks.value) {
      Initial() || Pending() || Success(data: []) => null,
      Success(:final data) => formatCount(data.length, 'bookmark'),
      // Their page says so, and can try again.
      Failure() => 'Bookmarks',
    };
    final status = [
      ?describeDownload(download) ?? progress?.text,
      if (book.isArchived) 'Archived',
    ].join(', ');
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
        Downloaded() => StartBuilder(
          widget.store.playback,
          isbn,
          builder: (context, isStarting) => _MainButton(
            isStarting ? startingIcon : Icons.play_arrow_rounded,
            isStarting
                ? 'Starting…'
                : hasStarted
                ? 'Resume'
                : 'Play',
            () => widget.store.play(isbn),
          ),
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
      if (status.isNotEmpty)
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
      if (bookmarks != null)
        TextButton.icon(
          onPressed: () => openBookmarks(context, widget.store, isbn),
          icon: const Icon(Icons.bookmarks_outlined),
          label: Text(bookmarks),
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
      TextButton(
        onPressed: () => setArchived(
          context,
          widget.store,
          isbn,
          isArchived: !book.isArchived,
        ),
        child: Text(book.isArchived ? 'Unarchive' : 'Archive'),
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
          ? chapterAt(chapters, state!.positionAt(clock.now()))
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
