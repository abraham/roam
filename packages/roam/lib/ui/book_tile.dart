import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/model/book_view.dart';
import 'package:roam/model/download_state.dart';
import 'package:roam/ui/book_actions.dart';
import 'package:roam/ui/book_route.dart';
import 'package:roam/ui/cover.dart';
import 'package:roam/ui/stores/app_store.dart';

/// A book as its cover, with its state on it and two or three lines below. Opens its
/// page, or what can be done with it after a long press.
class BookTile extends StatelessWidget {
  const BookTile(
    this.store,
    this.book, {
    required this.size,
    this.heroTag,
    this.showsStatus = false,
    this.number,
    super.key,
  });

  final AppStore store;
  final ValueListenable<BookView> book;

  /// Of the cover, and the width of all of it.
  final double size;
  final String? heroTag;

  /// Says how much is left instead of who wrote it.
  final bool showsStatus;

  /// Such as `Book 2`, in a series.
  final String? number;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: book,
    builder: (context, book, _) {
      final tag = heroTag ?? coverTag(book.isbn);
      final (icon: _, :label, :run) = mainAction(context, store, book);
      return CoverTile(
        size: size,
        cover: Cover(
          store.covers,
          book,
          size: size,
          heroTag: tag,
          overlay: _State.of(book),
        ),
        title: book.title,
        text: showsStatus
            ? book.progress?.text ?? ''
            : [?number, if (book.authors.isNotEmpty) book.authors].join(', '),
        label: _describe(book, number),
        onTap: () => openBook(context, store, this.book, heroTag: tag),
        onLongPress: () => openActions(context, store, this.book),
        actions: {CustomSemanticsAction(label: label): run},
      );
    },
  );

  /// Everything that the state on the cover shows.
  static String _describe(BookView book, String? number) => [
    book.title,
    ?number,
    if (book.authors.isNotEmpty) book.authors,
    ?book.progress?.text,
    describeDownload(book.download) ??
        (book.download is Downloaded ? 'Downloaded' : 'Not downloaded'),
    if (book.isArchived) 'Archived',
  ].join(', ');
}

/// A cover with two lines of a title and one of text below.
class CoverTile extends StatelessWidget {
  const CoverTile({
    required this.size,
    required this.cover,
    required this.title,
    required this.text,
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.actions = const {},
    super.key,
  });

  /// Of the cover, and the width of all of it.
  final double size;
  final Widget cover;
  final String title;
  final String text;

  /// For screen readers, instead of everything else.
  final String label;
  final VoidCallback onTap;

  /// Shows what else can be done.
  final VoidCallback? onLongPress;
  final Map<CustomSemanticsAction, VoidCallback> actions;

  static const _titleLines = 2;
  static const _space = 8.0;

  /// The height of all of it, which is the same for every book so that a grid can be
  /// laid out without building the rest.
  static double heightOf(BuildContext context, double size) {
    final (title, text) = _styles(context);
    final scaler = MediaQuery.textScalerOf(context);
    double line(TextStyle style) =>
        (scaler.scale(style.fontSize!) * (style.height ?? 1.4)).ceilToDouble();
    return size + _space + line(title) * _titleLines + line(text) + 1;
  }

  static (TextStyle, TextStyle) _styles(BuildContext context) {
    final ThemeData(:textTheme, colorScheme: colors) = Theme.of(context);
    return (
      textTheme.titleSmall!,
      textTheme.bodySmall!.copyWith(color: colors.onSurfaceVariant),
    );
  }

  @override
  Widget build(BuildContext context) {
    final (titleStyle, textStyle) = _styles(context);
    return Semantics(
      container: true,
      button: true,
      label: label,
      onTap: onTap,
      onLongPress: onLongPress,
      onLongPressHint: onLongPress == null ? null : 'More actions',
      customSemanticsActions: actions,
      child: ExcludeSemantics(
        child: Stack(
          children: [
            SizedBox(
              width: size,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  cover,
                  const SizedBox(height: _space),
                  Text(
                    title,
                    style: titleStyle,
                    maxLines: _titleLines,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    text,
                    style: textStyle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            // On top, since the cover would hide it.
            Positioned.fill(
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: onTap,
                  onLongPress: onLongPress,
                  onSecondaryTap: onLongPress,
                  borderRadius: BorderRadius.circular(coverRadius(size)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// How far the listener is, and whether the book is on this device.
class _State extends StatelessWidget {
  const _State(this.book);

  /// Most books have nothing to show, or are only dimmed, and there are many of them.
  static Widget? of(BookView book) => switch ((book.download, book.progress)) {
    _ when book.isArchived => _State(book),
    (Downloaded(), null) => null,
    (NotDownloaded(), null) => const ColoredBox(color: _dimmed),
    _ => _State(book),
  };

  final BookView book;

  /// Books that need a network are a bit in the background.
  static const _dimmed = Color(0x33000000);

  /// Enough to see what is on it.
  static const _dark = Color(0x99000000);

  @override
  Widget build(BuildContext context) {
    final BookView(:download, :progress) = book;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (download is! Downloaded)
          ColoredBox(color: download is NotDownloaded ? _dimmed : _dark),
        if (_download(context, download) case final state?)
          Center(child: state),
        if (book.isArchived)
          const Align(
            alignment: Alignment.topRight,
            child: _Badge(Icons.archive_outlined, isQuiet: true),
          ),
        if (progress != null &&
            !progress.isFinished &&
            progress.percent != null)
          Align(
            alignment: Alignment.bottomCenter,
            child: LinearProgressIndicator(
              value: progress.percent! / 100,
              minHeight: 5,
              backgroundColor: _dark,
              // The rest of the cover is behind it, so it has no gaps.
              trackGap: 0,
              stopIndicatorRadius: 0,
              borderRadius: BorderRadius.zero,
            ),
          )
        else if (progress != null)
          Align(
            alignment: Alignment.bottomRight,
            child: _Badge(
              // Where the listener is isn't always known.
              progress.isFinished
                  ? Icons.check_rounded
                  : Icons.headphones_rounded,
            ),
          ),
      ],
    );
  }

  static Widget? _download(BuildContext context, DownloadState download) =>
      switch (download) {
        NotDownloaded() || Downloaded() => null,
        DownloadWaiting() => const Icon(
          Icons.downloading_rounded,
          color: Colors.white,
          size: 32,
        ),
        Downloading(:final percent) => SizedBox.square(
          dimension: 36,
          child: CircularProgressIndicator(
            value: percent / 100,
            strokeWidth: 4,
            backgroundColor: Colors.white24,
          ),
        ),
        DownloadFailed() => Icon(
          Icons.error_outline_rounded,
          color: Theme.of(context).colorScheme.error,
          size: 32,
        ),
      };
}

class _Badge extends StatelessWidget {
  const _Badge(this.icon, {this.isQuiet = false});

  final IconData icon;
  final bool isQuiet;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(6),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isQuiet ? colors.surfaceContainerHigh : colors.primary,
          shape: BoxShape.circle,
        ),
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Icon(
            icon,
            size: 16,
            color: isQuiet ? colors.onSurface : colors.onPrimary,
          ),
        ),
      ),
    );
  }
}
