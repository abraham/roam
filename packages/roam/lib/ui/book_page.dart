import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/model/book_view.dart';
import 'package:roam/model/bookmark_view.dart';
import 'package:roam/model/chapter_view.dart';
import 'package:roam/model/download_state.dart';
import 'package:roam/model/group_view.dart';
import 'package:roam/model/length.dart';
import 'package:roam/model/remote_data.dart';
import 'package:roam/model/settings.dart';
import 'package:roam/ui/book_actions.dart';
import 'package:roam/ui/book_row.dart';
import 'package:roam/ui/bookmarks_sheet.dart';
import 'package:roam/ui/chapters_sheet.dart';
import 'package:roam/ui/cover.dart';
import 'package:roam/ui/group_chip.dart';
import 'package:roam/ui/loading.dart';
import 'package:roam/ui/page_bar.dart';
import 'package:roam/ui/player_bar.dart';
import 'package:roam/ui/start_builder.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/theme.dart';
import 'package:roam/ui/time.dart';

/// Everything about a book, by what it is for: which book it is, listening to it, what it
/// is about, and what it has in common with others. The first two are there before the
/// rest is loaded.
class BookPage extends StatefulWidget {
  const BookPage(this.store, this.book, {required this.heroTag, super.key});

  final AppStore store;
  final ValueListenable<BookView> book;

  /// Of the cover.
  final String heroTag;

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
    listenable: Listenable.merge([
      widget.book,
      _details,
      _bookmarks,
      widget.store.settings,
    ]),
    builder: (context, _) {
      final book = widget.book.value;
      return Scaffold(
        extendBodyBehindAppBar: true,
        appBar: PageBar(
          color: coverColor(book.color),
          actions: [
            IconButton(
              icon: const Icon(Icons.more_vert_rounded),
              tooltip: 'More for this book',
              onPressed: () => openActions(
                context,
                widget.store,
                widget.book,
                hasMain: false,
              ),
            ),
          ],
        ),
        body: DecoratedBox(
          decoration: coverBackground(book.color),
          child: CustomScrollView(
            slivers: [
              const PageStart(),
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
        extendBody: true,
        bottomNavigationBar: PlayerBar(widget.store),
      );
    },
  );

  Widget _content(BuildContext context, BookView book, BookDetails? details) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ..._header(context, book, details),
          const SizedBox(height: 16),
          ..._listening(context, book, details),
          ..._loading(context),
          if (details?.description case final description?) ...[
            const _Heading('About'),
            _Description(description),
          ],
          if (details != null) ..._common(details),
        ],
      );

  /// A full cast would leave no space for the buttons.
  static bool _isCast(List<String> narrators) => narrators.length > 3;

  List<Widget> _header(
    BuildContext context,
    BookView book,
    BookDetails? details,
  ) {
    final ThemeData(:textTheme, colorScheme: colors) = Theme.of(context);
    final quiet = textTheme.bodyMedium?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final narrators = details?.narrators ?? const [];
    final length = _length(book, details);
    final year = details?.year;
    return [
      Center(
        child: LayoutBuilder(
          builder: (context, constraints) => Cover(
            widget.store.covers,
            book,
            size: constraints.maxWidth.clamp(0, 224),
            heroTag: widget.heroTag,
            movesWithPage: true,
          ),
        ),
      ),
      const SizedBox(height: 20),
      Semantics(
        header: true,
        child: Text(
          book.title,
          style: textTheme.headlineSmallEmphasized,
          textAlign: TextAlign.center,
        ),
      ),
      if (details?.subtitle case final subtitle?)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(subtitle, style: quiet, textAlign: TextAlign.center),
        ),
      const SizedBox(height: 8),
      Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final author in book.authorNames)
            GroupChip(widget.store, GroupId.author(author)),
          if (!_isCast(narrators))
            for (final narrator in narrators)
              GroupChip(widget.store, GroupId(GroupKind.narrator, narrator)),
        ],
      ),
      if (length != null || year != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            [?length?.text, ?year].join('  ·  '),
            semanticsLabel: [
              ?length?.label,
              if (year != null) 'Published $year',
            ].join(', '),
            style: quiet,
            textAlign: TextAlign.center,
          ),
        ),
    ];
  }

  /// How long the book is, and how long that takes at its speed. The label is for screen
  /// readers.
  ({String text, String label})? _length(BookView book, BookDetails? details) {
    final length = details?.length;
    if (length == null) return null;
    final text = formatLength(length);
    final speed = book.ownSpeed ?? widget.store.settings.value.speed;
    if (speed == 100) return (text: text, label: text);
    final heard = formatLength(atSpeed(length, speed));
    return (
      text: '$text ($heard at ${formatSpeed(speed)})',
      label: '$text, $heard at ${speed / 100} times the speed',
    );
  }

  /// Says how it is going with what isn't in the [BookView].
  List<Widget> _loading(BuildContext context) {
    final ThemeData(:textTheme, colorScheme: colors) = Theme.of(context);
    final quiet = textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant);
    return switch (_details.value) {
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
      Success() => const [],
    };
  }

  /// What other books can have too, and isn't at the top.
  List<Widget> _common(BookDetails details) {
    final BookDetails(:series, :seriesName, :narrators) = details;
    final rows = [
      for (final (title, kind, names) in [
        (
          'Narrators',
          GroupKind.narrator,
          _isCast(narrators) ? narrators : const <String>[],
        ),
        ('Series', GroupKind.series, [?seriesName]),
        ('Genres', GroupKind.genre, details.genres),
        ('Publisher', GroupKind.publisher, [?details.publisher]),
      ])
        if (names.isNotEmpty)
          _DetailRow(title, [
            for (final name in names)
              GroupChip(
                widget.store,
                GroupId(kind, name),
                label: kind == GroupKind.series ? series : null,
              ),
          ]),
    ];
    return [if (rows.isNotEmpty) const _Heading('Details'), ...rows];
  }

  List<Widget> _listening(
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
    final main = switch (download) {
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
    };
    return [
      if (chapters.length > 1)
        Row(
          spacing: 8,
          children: [
            Expanded(child: main),
            IconButton.filledTonal(
              style: const ButtonStyle(sizeVariant: ButtonSizeVariant.medium),
              icon: const Icon(Icons.format_list_bulleted_rounded),
              tooltip: '${chapters.length} chapters',
              onPressed: () => _openChapters(context, book, chapters),
            ),
          ],
        )
      else
        main,
      if (download case DownloadWaiting() || Downloading())
        ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.only(top: 24),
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
          padding: const EdgeInsets.only(top: 18),
          child: ListeningProgress(percent),
        ),
      if (status.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(status, textAlign: TextAlign.center),
        ),
      if (bookmarks != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: FilledButton.tonalIcon(
            onPressed: () => openBookmarks(context, widget.store, isbn),
            icon: const Icon(Icons.bookmarks_outlined),
            label: Text(bookmarks),
          ),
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

/// Whether there is no space for two things next to each other.
bool _isNarrow(BuildContext context, BoxConstraints constraints) =>
    constraints.maxWidth < 300 * textScaleOf(context);

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 28, bottom: 8),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleMediumEmphasized,
      ),
    ),
  );
}

/// The start of a description, and the rest of it for those who want that.
class _Description extends StatefulWidget {
  const _Description(this.text);

  final String text;

  @override
  State<_Description> createState() => _DescriptionState();
}

class _DescriptionState extends State<_Description> {
  static const _lines = 5;

  var _isOpen = false;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyLarge;
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.text,
            style: style,
            maxLines: _isOpen ? null : _lines,
            overflow: _isOpen ? null : TextOverflow.ellipsis,
          ),
          if (_isLong(context, style, constraints.maxWidth))
            TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => setState(() => _isOpen = !_isOpen),
              child: Text(_isOpen ? 'Read less' : 'Read more'),
            ),
        ],
      ),
    );
  }

  /// Measures it the way that [Text] draws it.
  bool _isLong(BuildContext context, TextStyle? style, double width) {
    final painter = TextPainter(
      text: TextSpan(
        text: widget.text,
        style: DefaultTextStyle.of(context).style
            .merge(style)
            .merge(
              MediaQuery.boldTextOf(context)
                  ? const TextStyle(fontWeight: FontWeight.bold)
                  : null,
            ),
      ),
      maxLines: _lines,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
    )..layout(maxWidth: width);
    final isLong = painter.didExceedMaxLines;
    painter.dispose();
    return isLong;
  }
}

/// Chips with what they are in front of them, or above with large text.
class _DetailRow extends StatelessWidget {
  const _DetailRow(this.title, this.chips);

  final String title;
  final List<Widget> chips;

  @override
  Widget build(BuildContext context) {
    final ThemeData(:textTheme, colorScheme: colors) = Theme.of(context);
    final title = Text(
      this.title,
      style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
    );
    final chips = Wrap(spacing: 8, runSpacing: 4, children: this.chips);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: LayoutBuilder(
        builder: (context, constraints) => _isNarrow(context, constraints)
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [title, chips],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // As high as a chip, so it is in the middle of the first line.
                  Container(
                    width: 88 * textScaleOf(context),
                    constraints: const BoxConstraints(
                      minHeight: kMinInteractiveDimension,
                    ),
                    alignment: AlignmentDirectional.centerStart,
                    child: title,
                  ),
                  Expanded(child: chips),
                ],
              ),
      ),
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
