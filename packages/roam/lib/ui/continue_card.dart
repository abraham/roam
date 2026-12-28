import 'package:material_ui/material_ui.dart';
import 'package:roam/model/book_view.dart';
import 'package:roam/ui/book_route.dart';
import 'package:roam/ui/book_row.dart';
import 'package:roam/ui/cover.dart';
import 'package:roam/ui/player_route.dart';
import 'package:roam/ui/start_builder.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/theme.dart';

/// The book to continue with, until something is played.
class ContinueCard extends StatelessWidget {
  const ContinueCard(this.store, {super.key});

  /// Of the card, without the space around it.
  static const shapeKey = ValueKey('continue');
  static const corners = BorderRadius.all(Radius.circular(28));

  final AppStore store;

  static String coverTagOf(String isbn) => 'continue-$isbn';

  /// The book that it shows, or null if there is none now.
  static String? isbnOf(AppStore store) =>
      store.playback.continuing.value ??
      (store.playback.state.value == null
          ? store.library.lastPlayed.value
          : null);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      store.library.lastPlayed,
      store.playback.state,
      store.playback.continuing,
    ]),
    builder: (context, _) {
      final isbn = isbnOf(store);
      final book = isbn == null ? null : store.library.find(isbn);
      if (book == null) return const SizedBox.shrink();
      final heroTag = coverTagOf(isbn!);
      return Padding(
        padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 16),
        child: ValueListenableBuilder(
          valueListenable: book,
          builder: (context, value, _) => Material(
            key: shapeKey,
            borderRadius: corners,
            clipBehavior: Clip.antiAlias,
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
            child: Ink(
              decoration: _background(context, value.color),
              child: InkWell(
                onTap: () => openBook(context, store, book, heroTag: heroTag),
                child: _Content(
                  store,
                  value,
                  cover: Cover(
                    store.covers,
                    value,
                    size: _coverSize,
                    heroTag: heroTag,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  static const _coverSize = 136.0;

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
}

/// The look of the card while it turns into the player. The cover moves on its own.
class ContinueCardPicture extends StatelessWidget {
  const ContinueCardPicture(this.store, {super.key});

  final AppStore store;

  @override
  Widget build(BuildContext context) {
    final book = store.library.find(ContinueCard.isbnOf(store) ?? '')?.value;
    if (book == null) return const SizedBox.shrink();
    return Ink(
      decoration: ContinueCard._background(context, book.color),
      child: _Content(
        store,
        book,
        cover: const SizedBox.square(dimension: ContinueCard._coverSize),
      ),
    );
  }
}

class _Content extends StatelessWidget {
  const _Content(this.store, this.book, {required this.cover});

  final AppStore store;
  final BookView book;
  final Widget cover;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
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
            onPressed: () => continueBook(context, store, book.isbn),
            icon: Icon(isStarting ? startingIcon : Icons.play_arrow_rounded),
            label: Text(isStarting ? 'Starting…' : 'Continue'),
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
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
      ),
    );
  }
}
