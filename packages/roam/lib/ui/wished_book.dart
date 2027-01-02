import 'package:material_ui/material_ui.dart';
import 'package:roam/model/group_view.dart';
import 'package:roam/ui/book_row.dart';
import 'package:roam/ui/book_tile.dart';
import 'package:roam/ui/cover.dart';
import 'package:roam/ui/match_page.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/theme.dart';

/// A book on the wishlist, in a grid. It leads to Libro.fm, which has everything else
/// about it.
class WishedTile extends StatelessWidget {
  const WishedTile(this.store, this.book, {required this.size, super.key});

  final AppStore store;
  final WishedBook book;
  final double size;

  @override
  Widget build(BuildContext context) => CoverTile(
    size: size,
    cover: Cover.other(store.covers, book.coverUrl, size: size),
    title: book.title,
    text: book.authors,
    label: [
      book.title,
      if (book.authors.isNotEmpty) book.authors,
      'On Libro.fm',
    ].join(', '),
    onTap: () => openOnLibroFm(context, store, book.page),
  );
}

/// The same for large text.
class WishedRow extends StatelessWidget {
  const WishedRow(this.store, this.book, {super.key});

  final AppStore store;
  final WishedBook book;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: InkWell(
      onTap: () => openOnLibroFm(context, store, book.page),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: pageMargin,
          vertical: 8,
        ),
        child: Row(
          spacing: 16,
          children: [
            Cover.other(store.covers, book.coverUrl, size: 72),
            Expanded(
              child: BookText(
                title: book.title,
                authors: book.authors,
                status: 'On Libro.fm',
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
