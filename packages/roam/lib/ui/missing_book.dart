import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/model/group_view.dart';
import 'package:roam/model/remote_data.dart';
import 'package:roam/model/store_link.dart';
import 'package:roam/ui/book_row.dart';
import 'package:roam/ui/book_tile.dart';
import 'package:roam/ui/cover.dart';
import 'package:roam/ui/match_page.dart';
import 'package:roam/ui/sheet.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/theme.dart';

/// Lets the books that the listener has stand out, and marks what is on the wishlist.
class _Dimmed extends StatelessWidget {
  const _Dimmed(this.book);

  final MissingBook book;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0x8C000000),
    child: book.wishPage == null
        ? null
        : const Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: EdgeInsets.all(8),
              child: Icon(
                Icons.favorite_rounded,
                size: 20,
                color: Colors.white,
              ),
            ),
          ),
  );
}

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
      overlay: _Dimmed(book),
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
              overlay: _Dimmed(book),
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

String _status(MissingBook book) {
  final isWished = book.wishPage != null;
  return switch (book.status) {
    MissingStatus.notOwned => isWished ? 'On wishlist' : 'Not owned',
    MissingStatus.inCollection =>
      isWished ? 'On wishlist, in a collection' : 'In a collection',
    MissingStatus.upcoming => [
      if (isWished) 'On wishlist',
      book.release ?? 'No date yet',
    ].join(', '),
  };
}

void _open(BuildContext context, AppStore store, MissingBook book) => openSheet(
  context,
  title: book.title,
  builder: (context) => _MissingDetails(store, book),
);

/// Says all of it, since a title can be cut off, and leads to where to get it.
class _MissingDetails extends StatefulWidget {
  const _MissingDetails(this.store, this.book);

  final AppStore store;
  final MissingBook book;

  @override
  State<_MissingDetails> createState() => _MissingDetailsState();
}

class _MissingDetailsState extends State<_MissingDetails> {
  late final ValueListenable<Loaded<StoreLink?>> _link;

  @override
  void initState() {
    super.initState();
    _link = widget.store.catalog.links.open(widget.book.id);
  }

  @override
  void dispose() {
    widget.store.catalog.links.close(widget.book.id);
    super.dispose();
  }

  String _describe() {
    final MissingBook(:number, :authors, :status, :release) = widget.book;
    final about = [?number, if (authors.isNotEmpty) authors].join(', ');
    return [
      if (about.isNotEmpty) about,
      switch ((status, release)) {
        (MissingStatus.notOwned, _) => "You don't have this book.",
        (MissingStatus.inCollection, _) =>
          'It is part of a collection that you have.',
        (MissingStatus.upcoming, final release?) =>
          "It isn't out yet. Expected: $release.",
        (MissingStatus.upcoming, null) => "It isn't out yet, and has no date.",
      },
      if (widget.book.wishPage != null) 'It is on your wishlist.',
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final _MissingDetails(:store, :book) = widget;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text(_describe(), textAlign: TextAlign.center),
        const SizedBox(height: 8),
        ValueListenableBuilder(
          valueListenable: _link,
          builder: (context, state, _) =>
              _getIt(context, switch ((book.wishPage, state.dataOrNull)) {
                // The listener chose that one, and there can be others.
                (final page?, final link) when link?.page != page => StoreLink(
                  page,
                  isPreorder: book.status == MissingStatus.upcoming,
                ),
                (_, final link) => link,
              }),
        ),
        FilledButton.tonal(
          onPressed: () => openOnHardcover(context, store, book.page),
          child: const Text('See it on Hardcover'),
        ),
        TextButton(
          onPressed: () {
            final navigator = Navigator.of(context)..pop();
            openOwnBooks(navigator.context, store, book);
          },
          child: const Text('I have this book'),
        ),
      ],
    );
  }

  /// Without a [link], such as while it is looked for or without a network, this searches
  /// the store. So it always leads there, and nobody has to wait.
  Widget _getIt(BuildContext context, StoreLink? link) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      FilledButton(
        onPressed: () => openOnLibroFm(
          context,
          widget.store,
          link?.page ?? widget.book.storeSearch,
        ),
        child: Text(switch (link) {
          null => 'Search Libro.fm',
          StoreLink(isPreorder: true) => 'Preorder on Libro.fm',
          _ => 'Get it on Libro.fm',
        }),
      ),
      if (link?.otherTitle case final title?)
        Text('It is called “$title” there.', textAlign: TextAlign.center),
    ],
  );
}
