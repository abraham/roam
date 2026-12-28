import 'package:hardcover/hardcover.dart';
import 'package:roam/model/fold.dart';

/// Finds the book of Hardcover that a book of Libro.fm is, among [candidates].
///
/// [byIsbn] is the one with its ISBN, if there is one. Mostly that is right, but Hardcover
/// has some books twice, and it can be the one that hardly anyone has. That one is missing
/// from series, so the one with the most readers is better. An ISBN can also be at another
/// book by mistake.
///
/// Null if none of them is certain enough.
HardcoverBook? matchBook({
  required String title,
  required String? subtitle,
  required List<String> authors,
  required HardcoverBook? byIsbn,
  required Iterable<HardcoverBook> candidates,
}) {
  final own = _Title.of(title, subtitle);
  final close = <HardcoverBook>[];
  final loose = <HardcoverBook>[];
  for (final book in candidates) {
    if (!hasSameAuthor(authors, book)) continue;
    switch (own.compare(_Title.of(book.title, book.subtitle))) {
      case _Likeness.close:
        close.add(book);
      case _Likeness.loose:
        loose.add(book);
      case _Likeness.none:
        break;
    }
  }
  if (byIsbn == null) return _mostRead(close) ?? _mostRead(loose);
  final isOther =
      own.compare(_Title.of(byIsbn.title, byIsbn.subtitle)) == _Likeness.none;
  // The title can be another one, such as in another country, if nothing fits better.
  return _mostRead([if (!isOther || close.isEmpty) byIsbn, ...close]);
}

/// Whether one of [authors] wrote [book].
bool hasSameAuthor(List<String> authors, HardcoverBook book) {
  final people = {...authors.map(_lastName)}..remove('');
  return book.authors.any((author) => people.contains(_lastName(author.name)));
}

/// What the title can be at Hardcover, to ask for exactly that.
Set<String> titlesOf(String title) => {
  for (final title in [title, title.split(_Title._end).first.trim()])
    if (title.isNotEmpty) ...[title, title.replaceAll('’', "'")],
};

/// The first one of those with the most readers.
HardcoverBook? _mostRead(List<HardcoverBook> books) => books.isEmpty
    ? null
    : books.reduce((a, b) => b.readerCount > a.readerCount ? b : a);

/// First names are often shortened, or left out for one of two people.
String _lastName(String name) => fold(name).split(' ').last;

enum _Likeness {
  none,

  /// Only one of them says more, such as `Dune` and `Dune: The Graphic Novel`.
  loose,
  close,
}

final class _Title {
  const _Title(this.main, this.rest);

  factory _Title.of(String title, String? subtitle) {
    final parts = title.split(_end);
    final main = fold(parts.first);
    final rest = [
      for (final part in [...parts.skip(1), ?subtitle])
        if (fold(part) case final words when !_says.hasMatch(words)) words,
    ].join(' ');
    // Such as a title that starts with a bracket.
    return main.isEmpty
        ? _Title(fold(title), '')
        : _Title(main.replaceFirst(_article, ''), rest);
  }

  /// Where the main title ends.
  static final _end = RegExp(r'[:;(\[]| [-–—] ');
  static final _article = RegExp('^(the|a|an) ');

  /// What says nothing about which book it is.
  static final _says = RegExp(
    r'^(|(the )?(un)?abridged( edition)?|audiobook|a novel|a novella|a memoir|'
    r'a thriller|a mystery|a romance|stories|poems|essays|a true story)$',
  );

  final String main;

  /// Everything after that, without spaces at the ends.
  final String rest;

  _Likeness compare(_Title other) {
    if (main != other.main) return _Likeness.none;
    if (rest == other.rest) return _Likeness.close;
    if (rest.isEmpty || other.rest.isEmpty) {
      // The one in the store often leaves it out, so only its own says something.
      return rest.isEmpty ? _Likeness.close : _Likeness.loose;
    }
    return rest.startsWith(other.rest) || other.rest.startsWith(rest)
        ? _Likeness.close
        : _Likeness.none;
  }
}
