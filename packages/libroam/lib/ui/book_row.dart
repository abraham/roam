import 'package:flutter/foundation.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/ui/book_actions.dart';
import 'package:libroam/ui/book_page.dart';
import 'package:libroam/ui/cover.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:libroam/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A book in the library. Opens its page.
class BookRow extends StatelessWidget {
  const BookRow(
    this.store,
    this.book, {
    this.number,
    this.saysNotStarted = false,
    super.key,
  });

  final AppStore store;
  final ValueListenable<BookView> book;

  /// Such as `Book 2`, in a series.
  final String? number;

  /// Where the point is to see what to listen to next.
  final bool saysNotStarted;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: book,
    builder: (context, book, _) => Row(
      children: [
        Expanded(
          child: MergeSemantics(
            child: InkWell(
              onTap: () => openBook(context, store, this.book),
              borderRadius: const BorderRadius.horizontal(
                right: Radius.circular(20),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(pageMargin, 8, 8, 8),
                child: Row(
                  spacing: 16,
                  children: [
                    Cover(
                      store.covers,
                      book,
                      size: 72,
                      heroTag: coverTag(book.isbn),
                    ),
                    Expanded(child: _text(context, book)),
                  ],
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: BookButton(store, book),
        ),
      ],
    ),
  );

  Widget _text(BuildContext context, BookView book) {
    final ThemeData(:textTheme, colorScheme: colors) = Theme.of(context);
    final BookView(:title, :authors, :progress, :download) = book;
    final status = [
      ?describeDownload(download) ??
          progress?.text ??
          (saysNotStarted ? 'Not started' : null),
      if (book.isArchived) 'Archived',
    ].join(', ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (number case final number?)
          Text(
            number,
            style: textTheme.labelMedium?.copyWith(color: colors.primary),
          ),
        Text(
          title,
          style: textTheme.titleMedium,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        if (authors.isNotEmpty)
          Text(
            authors,
            style: textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        if (status.isNotEmpty)
          Text(
            status,
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        if (progress case BookProgress(:final percent?, isFinished: false))
          ListeningProgress(percent),
      ],
    );
  }
}

/// How far the listener is, as a line. There is always text that says the same.
class ListeningProgress extends StatelessWidget {
  const ListeningProgress(this.percent, {super.key});

  final int percent;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Padding(
      padding: const EdgeInsets.only(top: 6),
      child: LinearProgressIndicator(value: percent / 100),
    ),
  );
}
