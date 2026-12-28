import 'package:flutter_test/flutter_test.dart';
import 'package:hardcover/hardcover.dart';
import 'package:roam/engine/catalog/match.dart';

/// Most of these are real: what Libro.fm sells, and what Hardcover answers.
void main() {
  var id = 0;
  HardcoverBook book(
    String title,
    String author, {
    String? subtitle,
    int readers = 10,
  }) => HardcoverBook(
    id: ++id,
    title: title,
    subtitle: subtitle,
    authors: [HardcoverAuthor(id: 1, name: author)],
    readerCount: readers,
  );

  HardcoverBook? match(
    String title,
    String author,
    List<HardcoverBook> candidates, {
    String? subtitle,
    HardcoverBook? byIsbn,
  }) => matchBook(
    title: title,
    subtitle: subtitle,
    authors: [author],
    byIsbn: byIsbn,
    candidates: candidates,
  );

  test('takes the one with the ISBN, although its title is another one', () {
    final right = book("Harry Potter and the Philosopher's Stone", 'Rowling');
    expect(
      match("Harry Potter and the Sorcerer's Stone", 'J.K. Rowling', [
        book('Quidditch', 'J.K. Rowling'),
      ], byIsbn: right),
      right,
    );
  });

  test('takes the one that people have, if a book is there twice', () {
    final rare = book('The Lovers', 'Vendela Vida', readers: 1);
    final real = book('The Lovers', 'Vendela Vida', readers: 7);
    final other = book('The Lovers', 'Alice Ferney', readers: 90);
    expect(
      match('The Lovers', 'Vendela Vida', [other, rare, real], byIsbn: rare),
      real,
    );
  });

  test('does not trust an ISBN that is at the wrong book', () {
    final wrong = book(
      "Hitchhiker's Guide To The Galaxy: The Filming of the Douglas Adams "
          'Classic',
      'Robbie Stamp',
      readers: 90,
    );
    final right = book("The Hitchhiker's Guide to the Galaxy", 'Douglas Adams');
    final film = book('The Making of a Film', 'Robbie Stamp', readers: 90);
    const title = "The Hitchhiker's Guide to the Galaxy";
    expect(match(title, 'Douglas Adams', [right], byIsbn: film), right);
    final popular = book(title, 'Douglas Adams', readers: 14000);
    expect(match(title, 'Douglas Adams', [popular], byIsbn: wrong), popular);
  });

  for (final (title, author, theirs, theirAuthor) in [
    ('Shit, Actually', 'Lindy West', 'Shit, Actually: The Guide', 'Lindy West'),
    ('Lost Memory of Skin', 'A. Banks', 'The Lost Memory of Skin', 'R. Banks'),
    ('All Tomorrow’s Parties', 'R. S.', "All Tomorrow's Parties", 'Rob S.'),
    ('La línea', 'Francisco Cantú', 'La Linea', 'Francisco Cantu'),
    ('White Oleander (Abridged)', 'J. Fitch', 'White Oleander', 'Janet Fitch'),
    ('We Are Water - A Novel', 'W. Lamb', 'We are water', 'Wally Lamb'),
  ]) {
    test('knows that "$title" is "$theirs"', () {
      final right = book(theirs, theirAuthor);
      expect(match(title, author, [right]), right);
    });
  }

  for (final (title, author, theirs, theirAuthor) in [
    // A study guide, which comes first in searches.
    ('Emma', 'Jane Austen', 'Study Guide: Emma by Jane Austen', 'SuperSummary'),
    ('Emma', 'Jane Austen', 'Emma', 'Alexander McCall Smith'),
    ('Thrawn: Alliances', 'Timothy Zahn', 'Thrawn: Treason', 'Timothy Zahn'),
    ('Dune', 'Frank Herbert', 'Dune Messiah', 'Frank Herbert'),
    ('Emma', '', 'Emma', ''),
  ]) {
    test('does not take "$theirs" by $theirAuthor for "$title"', () {
      expect(match(title, author, [book(theirs, theirAuthor)]), isNull);
    });
  }

  test('prefers the one with the same subtitle to a more popular one', () {
    final novel = book('Dune', 'Frank Herbert', readers: 30000);
    final comic = book('Dune: The Graphic Novel', 'Frank Herbert');
    expect(
      match('Dune', 'Frank Herbert', [
        novel,
        comic,
      ], subtitle: 'The Graphic Novel'),
      comic,
    );
    expect(match('Dune', 'Frank Herbert', [novel, comic]), novel);
    // With the ISBN, there is no doubt at all.
    expect(
      match('Dune: The Graphic Novel', 'Herbert', [novel], byIsbn: comic),
      comic,
    );
  });

  test('asks for the title without what follows it too', () {
    expect(titlesOf('Thrawn: Alliances'), {'Thrawn: Alliances', 'Thrawn'});
    expect(titlesOf('All Tomorrow’s Parties'), {
      'All Tomorrow’s Parties',
      "All Tomorrow's Parties",
    });
    expect(titlesOf('(untitled)'), {'(untitled)'});
  });
}
