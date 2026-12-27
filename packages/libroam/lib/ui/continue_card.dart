import 'package:libroam/model/book_view.dart';
import 'package:libroam/ui/book_page.dart';
import 'package:libroam/ui/book_row.dart';
import 'package:libroam/ui/cover.dart';
import 'package:libroam/ui/start_builder.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:libroam/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The book to continue with, until something is played.
class ContinueCard extends StatelessWidget {
  const ContinueCard(this.store, {super.key});

  final AppStore store;

  /// The book that it shows, or null if there is none now.
  static String? isbnOf(AppStore store) => store.playback.state.value == null
      ? store.library.lastPlayed.value
      : null;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      store.library.lastPlayed,
      store.playback.state,
    ]),
    builder: (context, _) {
      final isbn = isbnOf(store);
      final book = isbn == null ? null : store.library.find(isbn);
      if (book == null) return const SizedBox.shrink();
      final heroTag = 'continue-$isbn';
      return Padding(
        padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 16),
        child: ValueListenableBuilder(
          valueListenable: book,
          builder: (context, value, _) => Material(
            borderRadius: BorderRadius.circular(28),
            clipBehavior: Clip.antiAlias,
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
            child: Ink(
              decoration: _background(context, value.color),
              child: InkWell(
                onTap: () => openBook(context, store, book, heroTag: heroTag),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: _content(context, value, heroTag),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  static BoxDecoration? _background(BuildContext context, int? color) =>
      color == null
      ? null
      : BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(color),
              Color.lerp(
                Color(color),
                Theme.of(context).colorScheme.surface,
                0.6,
              )!,
            ],
          ),
        );

  Widget _content(BuildContext context, BookView book, String heroTag) {
    final textTheme = Theme.of(context).textTheme;
    final cover = Cover(store.covers, book, size: 136, heroTag: heroTag);
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(
          book.title,
          style: textTheme.titleLargeEmphasized,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        if (book.authors.isNotEmpty)
          Text(
            book.authors,
            style: textTheme.bodyMedium,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        if (book.progress case final progress?)
          Text(progress.text, style: textTheme.bodySmall),
        if (book.progress?.percent case final percent?)
          ListeningProgress(percent),
        const SizedBox(height: 4),
        StartBuilder(
          store.playback,
          book.isbn,
          builder: (context, isStarting) => FilledButton.icon(
            onPressed: () => store.play(book.isbn),
            icon: Icon(isStarting ? startingIcon : Icons.play_arrow_rounded),
            label: Text(isStarting ? 'Starting…' : 'Continue'),
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) =>
          // The text needs at least as much space as the cover.
          constraints.maxWidth < 150 * textScaleOf(context) + 152
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 16,
              children: [cover, text],
            )
          : Row(
              spacing: 16,
              children: [
                cover,
                Expanded(child: text),
              ],
            ),
    );
  }
}
