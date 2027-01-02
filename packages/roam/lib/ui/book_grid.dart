import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:roam/model/book_view.dart';
import 'package:roam/model/group_view.dart';
import 'package:roam/model/settings.dart';
import 'package:roam/ui/book_row.dart';
import 'package:roam/ui/book_tile.dart';
import 'package:roam/ui/message.dart';
import 'package:roam/ui/missing_book.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/stores/library_store.dart';
import 'package:roam/ui/theme.dart';
import 'package:roam/ui/wished_book.dart';

/// Chooses which books to show. Those that are downloaded can also be, for example, in
/// progress, but a book is only one of the others. The archived ones are apart from all
/// that, so they can be filtered in the same way.
class BookFilters extends StatelessWidget {
  const BookFilters(
    this.filter, {
    required this.hasArchived,
    required this.onChanged,
    this.wishlist,
    super.key,
  });

  final LibraryFilter filter;

  /// Whether there is anything to find with the filter for that.
  final bool hasArchived;
  final ValueChanged<LibraryFilter> onChanged;

  /// Chooses the wishlist instead of the library, or null where that can't be.
  final ({bool isShown, ValueChanged<bool> onChanged})? wishlist;

  @override
  Widget build(BuildContext context) {
    final (:isDownloaded, :reading, :isArchived) = filter;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 12),
      child: Row(
        spacing: 8,
        children: [
          FilterChip(
            label: const Text('Downloaded'),
            selected: isDownloaded,
            onSelected: (isSelected) => onChanged((
              isDownloaded: isSelected,
              reading: reading,
              isArchived: isArchived,
            )),
          ),
          for (final (choice, text) in const [
            (Reading.inProgress, 'In progress'),
            (Reading.notStarted, 'Not started'),
            (Reading.finished, 'Finished'),
          ])
            FilterChip(
              label: Text(text),
              selected: reading == choice,
              onSelected: (isSelected) => onChanged((
                isDownloaded: isDownloaded,
                reading: isSelected ? choice : null,
                isArchived: isArchived,
              )),
            ),
          // It stays after the last one was brought back, so it can be turned off.
          if (isArchived || hasArchived)
            FilterChip(
              label: const Text('Archived'),
              selected: isArchived,
              onSelected: (isSelected) => onChanged((
                isDownloaded: isDownloaded,
                reading: reading,
                isArchived: isSelected,
              )),
            ),
          if (wishlist case (:final isShown, :final onChanged))
            FilterChip(
              label: const Text('Wishlist'),
              selected: isShown,
              onSelected: onChanged,
            ),
        ],
      ),
    );
  }
}

/// What the grid below has, and its order.
class BookGridHeader extends StatelessWidget {
  const BookGridHeader(this.store, this.title, {super.key});

  final AppStore store;
  final Widget title;

  static String _describe(LibrarySort sort) => switch (sort) {
    LibrarySort.newest => 'Newest',
    LibrarySort.title => 'Title',
    LibrarySort.author => 'Author',
    LibrarySort.recentlyPlayed => 'Recently played',
  };

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(pageMargin, 0, 4, 4),
    child: ValueListenableBuilder(
      valueListenable: store.settings,
      builder: (context, settings, _) => Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          // As wide as there is space, so the button is at the end.
          const SizedBox(width: double.infinity),
          title,
          PopupMenuButton<LibrarySort>(
            tooltip: 'Sort books',
            initialValue: settings.sort,
            onSelected: (sort) =>
                store.changeSettings(store.settings.value.copyWith(sort: sort)),
            itemBuilder: (context) => [
              for (final sort in LibrarySort.values)
                CheckedPopupMenuItem(
                  value: sort,
                  checked: sort == settings.sort,
                  child: Text(_describe(sort)),
                ),
            ],
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    const Icon(Icons.sort_rounded, size: 20),
                    Text(
                      _describe(settings.sort),
                      semanticsLabel:
                          'Sorted by ${_describe(settings.sort).toLowerCase()}',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// The books by their covers. With large text, there is no space for that below a cover,
/// so it is a list.
class BookGrid extends StatelessWidget {
  const BookGrid(
    this.store,
    this.entries, {
    this.saysNotStarted = false,
    super.key,
  });

  final AppStore store;
  final List<GroupEntry> entries;

  /// See [BookRow.saysNotStarted].
  final bool saysNotStarted;

  static const _space = 12.0;

  @override
  Widget build(BuildContext context) {
    if (textScaleOf(context) > 1.5) {
      return SliverList.builder(
        itemCount: entries.length,
        itemBuilder: (context, index) => switch (entries[index]) {
          OwnBook(:final isbn, :final number) => BookRow(
            store,
            store.library.book(isbn),
            number: number,
            saysNotStarted: saysNotStarted,
            key: ValueKey(isbn),
          ),
          final MissingBook book => MissingRow(
            store,
            book,
            key: ValueKey(book.id),
          ),
          final WishedBook book => WishedRow(
            store,
            book,
            key: ValueKey(book.isbn),
          ),
        },
      );
    }
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: pageMargin),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.crossAxisExtent;
          // Three on a phone, and larger ones where there is more space.
          final wanted = width < 600 ? 100.0 : 144.0;
          final columns = max(2, (width + _space) ~/ (wanted + _space));
          final size = (width - _space * (columns - 1)) / columns;
          return SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: _space,
              mainAxisSpacing: 16,
              mainAxisExtent: CoverTile.heightOf(context, size),
            ),
            itemCount: entries.length,
            itemBuilder: (context, index) => switch (entries[index]) {
              OwnBook(:final isbn, :final number) => BookTile(
                store,
                store.library.book(isbn),
                size: size,
                number: number,
                key: ValueKey(isbn),
              ),
              final MissingBook book => MissingTile(
                store,
                book,
                size: size,
                key: ValueKey(book.id),
              ),
              final WishedBook book => WishedTile(
                store,
                book,
                size: size,
                key: ValueKey(book.isbn),
              ),
            },
          );
        },
      ),
    );
  }
}

/// Instead of the grid if no book has the filters.
class NoSuchBooks extends StatelessWidget {
  const NoSuchBooks({required this.onShowAll, super.key});

  final VoidCallback onShowAll;

  @override
  Widget build(BuildContext context) => WholePage(
    Message(
      Icons.filter_alt_off_outlined,
      'No such books',
      'None of your books are like this now.',
      action: FilledButton.tonal(
        onPressed: onShowAll,
        child: const Text('Show all books'),
      ),
    ),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(text, style: Theme.of(context).textTheme.titleMediumEmphasized),
  );
}

/// Something that takes the whole page.
class WholePage extends StatelessWidget {
  const WholePage(this.child, {super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => SliverFillRemaining(
    hasScrollBody: false,
    child: Padding(
      // The player is over the end of the page.
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      child: child,
    ),
  );
}
