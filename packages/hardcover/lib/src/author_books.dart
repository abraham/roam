import 'package:collection/collection.dart';

import 'book.dart';

/// An author with what they wrote.
final class HardcoverAuthorBooks {
  const HardcoverAuthorBooks({required this.author, this.books = const []});

  /// Another one than was asked for, if that one was merged into it.
  final HardcoverAuthor author;

  /// The most popular first.
  final List<HardcoverBook> books;

  @override
  bool operator ==(Object other) =>
      other is HardcoverAuthorBooks &&
      author == other.author &&
      const ListEquality<HardcoverBook>().equals(books, other.books);

  @override
  int get hashCode => Object.hash(author, books.length);

  @override
  String toString() => 'HardcoverAuthorBooks($author, ${books.length} books)';
}
