import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:roam/model/group_view.dart';
import 'package:roam/ui/book_row.dart';
import 'package:roam/ui/book_tile.dart';
import 'package:roam/ui/cover.dart';
import 'package:roam/ui/sheet.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/theme.dart';

/// Lets the books that the listener has stand out.
const _dimmed = ColoredBox(color: Color(0x8C000000));

/// A book of a series that the listener doesn't have, in a grid with those they have.
class MissingTile extends StatelessWidget {
  const MissingTile(this.store, this.book, {required this.size, super.key});

  final AppStore store;
  final MissingBook book;
  final double size;

  @override
  Widget build(BuildContext context) => CoverTile(
    size: size,
    cover: Cover.other(
      store.covers,
      book.coverUrl,
      size: size,
      overlay: _dimmed,
    ),
    title: book.title,
    text: switch (book) {
      MissingBook(:final number?, :final release?) => '$number, $release',
      MissingBook(:final number?) => '$number, ${_status(book).toLowerCase()}',
      _ => _status(book),
    },
    label: [
      book.title,
      ?book.number,
      if (book.authors.isNotEmpty) book.authors,
      _status(book),
    ].join(', '),
    onTap: () => _open(context, store, book),
  );
}

/// The same for large text.
class MissingRow extends StatelessWidget {
  const MissingRow(this.store, this.book, {super.key});

  final AppStore store;
  final MissingBook book;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: InkWell(
      onTap: () => _open(context, store, book),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: pageMargin,
          vertical: 8,
        ),
        child: Row(
          spacing: 16,
          children: [
            Cover.other(
              store.covers,
              book.coverUrl,
              size: 72,
              overlay: _dimmed,
            ),
            Expanded(
              child: BookText(
                number: book.number,
                title: book.title,
                authors: book.authors,
                status: _status(book),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

String _status(MissingBook book) => switch (book.status) {
  MissingStatus.notOwned => 'Not owned',
  MissingStatus.inCollection => 'In a collection',
  MissingStatus.upcoming => book.release ?? 'No date yet',
};

/// Says all of it, since a title can be cut off, and leads to more.
void _open(BuildContext context, AppStore store, MissingBook book) => openSheet(
  context,
  title: book.title,
  builder: (context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 24,
    children: [
      Text(
        [
          if ([
                ?book.number,
                if (book.authors.isNotEmpty) book.authors,
              ].join(', ')
              case final text when text.isNotEmpty)
            text,
          switch ((book.status, book.release)) {
            (MissingStatus.notOwned, _) => "You don't have this book.",
            (MissingStatus.inCollection, _) =>
              'It is part of a collection that you have.',
            (MissingStatus.upcoming, final release?) =>
              "It isn't out yet. Expected: $release.",
            (MissingStatus.upcoming, null) =>
              "It isn't out yet, and has no date.",
          },
        ].join('\n'),
        textAlign: TextAlign.center,
      ),
      FilledButton.tonal(
        onPressed: () => openOnHardcover(context, store, book.page),
        child: const Text('See it on Hardcover'),
      ),
    ],
  ),
);

void openOnHardcover(BuildContext context, AppStore store, String page) {
  final messenger = ScaffoldMessenger.of(context);
  unawaited(
    store.openPage(page).then((isOpen) {
      if (isOpen || !messenger.mounted) return;
      messenger
        ..clearSnackBars()
        ..showSnackBar(const SnackBar(content: Text('This needs a browser.')));
    }),
  );
}
