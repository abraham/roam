import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/model/book_view.dart';
import 'package:roam/ui/book_page.dart';
import 'package:roam/ui/cover.dart';
import 'package:roam/ui/growing_route.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/theme.dart';

/// Of the cover that moves between the library and the page of its book.
String coverTag(String isbn) => 'book-$isbn';

/// [heroTag] is the one of the cover that was tapped, since a page can have the same
/// book twice.
void openBook(
  BuildContext context,
  AppStore store,
  ValueListenable<BookView> book, {
  required String heroTag,
}) => unawaited(
  Navigator.of(context).push(BookRoute(store, book, heroTag: heroTag)),
);

/// The cover of a book grows into the book's page.
class BookRoute extends GrowingRoute {
  BookRoute(AppStore store, this.book, {required this.heroTag})
    : super(builder: (context) => BookPage(store, book, heroTag: heroTag));

  final ValueListenable<BookView> book;
  final String heroTag;

  @override
  Rect? findStart(BuildContext context, BuildContext? below) {
    Element? cover;
    void look(Element element) {
      if (cover != null) return;
      if (element.widget case Hero(:final tag) when tag == heroTag) {
        cover = element;
      } else {
        element.visitChildren(look);
      }
    }

    below?.visitChildElements(look);
    final box = cover?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return MatrixUtils.transformRect(
      box.getTransformTo(below!.findRenderObject()),
      Offset.zero & box.size,
    );
  }

  @override
  BorderRadius cornersOf(Rect start) =>
      BorderRadius.circular(coverRadius(start.width));

  @override
  Color colorOf(BuildContext context) => coverColor(book.value.color);
}
