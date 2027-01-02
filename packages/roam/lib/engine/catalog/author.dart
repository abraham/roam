import 'package:collection/collection.dart';
import 'package:hardcover/hardcover.dart';
import 'package:roam/engine/catalog/match.dart';
import 'package:roam/engine/catalog/missing.dart';
import 'package:roam/engine/catalog/series.dart';
import 'package:roam/engine/database/database.dart';
import 'package:roam/model/group_names.dart';
import 'package:roam/model/group_view.dart';

/// Finds out who the author called [name] is at Hardcover, by who wrote [books] there.
/// Those are the books of the author in the library, and [authors] has all by ISBN.
///
/// Null if nobody there has that name.
HardcoverAuthor? findAuthor(
  String name,
  List<StoredBook> books,
  Map<String, List<HardcoverAuthor>> authors,
) {
  final key = groupKey(GroupKind.author, name);
  final found = <int, List<HardcoverAuthor>>{};
  for (final book in books) {
    for (final author in authors[book.isbn] ?? const <HardcoverAuthor>[]) {
      if (groupKey(GroupKind.author, author.name) == key) {
        (found[author.id] ??= []).add(author);
      }
    }
  }
  // Hardcover can have the same person twice.
  return maxBy(found.values, (same) => same.length)?.first;
}

/// Anthologies have more, and are by nobody in particular.
const _maxAuthors = 4;

final class _Section {
  _Section(this.name, {this.id, this.isNamedByLibroFm = false});

  final String name;

  /// The series at Hardcover, or null if it wasn't found.
  final int? id;
  final bool isNamedByLibroFm;
  final books = <({double? position, GroupEntry entry})>[];

  bool get hasOwn => books.any((book) => book.entry is OwnBook);
}

/// Puts the books of the listener into [all] books of an author, by their series.
///
/// [group] are those that Libro.fm says are by the author. Others of the [library] can be
/// too, by what Hardcover says: [matches] and [places] have that by ISBN. [collections] are
/// those that the listener has, by the series that they are of.
///
/// Of what the listener doesn't have, this only has what is worth showing, or in [wishes],
/// which is from [findWishes]. A famous author has hundreds of others.
List<GroupSection> authorSections(
  List<HardcoverBook> all, {
  required List<StoredBook> group,
  required List<StoredBook> library,
  required Map<String, StoredMatch> matches,
  required Map<String, List<StoredPlace>> places,
  required Map<int, List<String>> collections,
  required DateTime now,
  Map<int, String> wishes = const {},
}) {
  final byId = {for (final book in all) book.id: book};
  final isInGroup = {for (final book in group) book.isbn};
  final own = [
    for (final book in library)
      if (isInGroup.contains(book.isbn) ||
          byId.containsKey(matches[book.isbn]?.bookId))
        book,
  ];
  final missing = {...byId};
  for (final book in own) {
    missing.remove(matches[book.isbn]?.bookId);
  }
  for (final book in own) {
    final match = matches[book.isbn];
    if (byId.containsKey(match?.bookId) || (match?.isChosen ?? false)) continue;
    // Hardcover has it too, but not as the book that was found.
    missing.remove(
      matchBook(
        title: book.title,
        subtitle: book.subtitle,
        authors: book.authors,
        byIsbn: null,
        candidates: missing.values,
      )?.id,
    );
  }

  final mostReaders = mostReadersOf(all);
  final sections = <_Section>[];
  final alone = <GroupEntry>[];
  _addOwn(own, places, sections, alone);

  final upcoming = <({DateTime? date, GroupEntry entry})>[];
  final missingAlone = <GroupEntry>[];
  for (final book in missing.values) {
    final isWished = wishes.containsKey(book.id);
    if (book.authors.length > _maxAuthors && !isWished) continue;
    final places = [
      for (final place in book.series)
        (
          seriesId: place.seriesId,
          name: place.name,
          position: place.position,
          isCompilation: place.isCompilation,
        ),
    ];
    final featured = places.where((s) => !s.isCompilation).firstOrNull;
    final (:isUpcoming, :release) = releaseOf(
      book,
      position: featured?.position,
      now: now,
    );
    if (!isWished &&
        !isWorthShowing(
          book,
          mostReaders: mostReaders,
          isUpcoming: isUpcoming,
          isMainBook: isMain(featured?.position),
        )) {
      continue;
    }
    MissingBook view(double? position) => missingBook(
      book,
      number: numberText(position),
      isUpcoming: isUpcoming,
      isInCollection: book.series.any(
        (place) =>
            collections[place.seriesId]?.any(
              (label) => covers(label, place.position),
            ) ??
            false,
      ),
      release: release,
      wishPage: wishes[book.id],
    );
    // The number says nothing without the series.
    if (isUpcoming) {
      final date =
          book.releaseDate ??
          switch (book.releaseYear) {
            final year? => DateTime.utc(year),
            null => null,
          };
      upcoming.add((date: date, entry: view(null)));
      continue;
    }
    if (_sectionOf(places, sections) case (final section, final position)?) {
      // Such as a translation of the one that is there.
      if (book.audioIsbns.isEmpty &&
          section.books.any((other) => other.position == position)) {
        continue;
      }
      section.books.add((position: position, entry: view(position)));
    } else {
      missingAlone.add(view(null));
    }
  }
  mergeSort(
    upcoming,
    compare: (a, b) => switch ((a.date, b.date)) {
      (final a?, final b?) => a.compareTo(b),
      (null, null) => 0,
      (null, _) => 1,
      (_, null) => -1,
    },
  );

  // A series with one book here says little, unless Libro.fm says it too.
  final shown = <_Section>[];
  for (final section in sections) {
    if (section.isNamedByLibroFm || section.books.length > 1) {
      shown.add(section);
      continue;
    }
    for (final (position: _, :entry) in section.books) {
      switch (entry) {
        case OwnBook(:final isbn):
          alone.add(OwnBook(isbn));
        case MissingBook(:final id):
          missingAlone.add(_withoutNumber(byId[id]!, entry));
        case WishedBook():
          // Only in the wishlist itself.
          break;
      }
    }
  }
  final byReaders = {for (final (index, book) in all.indexed) book.id: index};
  missingAlone.sortBy<num>((entry) => byReaders[(entry as MissingBook).id]!);
  return [
    // The ones of the listener by name, and then the others, the most popular first.
    for (final section in [
      ...shown
          .where((section) => section.hasOwn)
          .sortedBy((section) => groupKey(GroupKind.series, section.name)),
      ...shown.whereNot((section) => section.hasOwn),
    ])
      GroupSection([
        for (final (position: _, :entry) in _inOrder(section.books)) entry,
      ], series: section.name),
    if (alone.isNotEmpty || missingAlone.isNotEmpty)
      GroupSection([...alone, ...missingAlone]),
    if (upcoming.isNotEmpty)
      GroupSection([
        for (final book in upcoming) book.entry,
      ], part: SeriesPart.upcoming),
  ];
}

/// Puts the books of the listener into the series that Libro.fm says, or else Hardcover.
void _addOwn(
  List<StoredBook> own,
  Map<String, List<StoredPlace>> places,
  List<_Section> sections,
  List<GroupEntry> alone,
) {
  void add(_Section section, StoredBook book, double? position) =>
      section.books.add((
        position: position,
        entry: OwnBook(book.isbn, number: numberText(position)),
      ));

  final bySeries = groupBy(
    own.where((book) => book.series != null),
    (book) => groupKey(GroupKind.series, book.series!),
  );
  for (final books in bySeries.values) {
    final name = books.first.series!;
    final id = findSeries(name, books, places);
    var section = id == null
        ? null
        : sections.firstWhereOrNull((section) => section.id == id);
    if (section == null) {
      section = _Section(name, id: id, isNamedByLibroFm: true);
      sections.add(section);
    }
    for (final book in books) {
      final place = places[book.isbn]?.firstWhereOrNull(
        (place) => place.seriesId == id,
      );
      add(section, book, place?.position ?? book.seriesNumber?.toDouble());
    }
  }
  for (final book in own) {
    if (book.series != null) continue;
    if (_sectionOf(places[book.isbn] ?? const [], sections)
        case (final section, final position)?) {
      add(section, book, position);
    } else {
      alone.add(OwnBook(book.isbn));
    }
  }
}

/// The section for a book that is in these series, and its position there. The most
/// important one is first, but one that Libro.fm knows is better, such as "Mistborn"
/// instead of a part of it. Null if it is in none.
(_Section, double?)? _sectionOf(
  List<StoredPlace> places,
  List<_Section> sections,
) {
  final all = places.where((place) => !place.isCompilation);
  for (final place in all) {
    for (final section in sections) {
      if (section.isNamedByLibroFm && section.id == place.seriesId) {
        return (section, place.position);
      }
    }
  }
  final featured = all.firstOrNull;
  if (featured == null) return null;
  var section = sections.firstWhereOrNull((s) => s.id == featured.seriesId);
  if (section == null) {
    section = _Section(featured.name, id: featured.seriesId);
    sections.add(section);
  }
  return (section, featured.position);
}

MissingBook _withoutNumber(HardcoverBook book, MissingBook view) => missingBook(
  book,
  number: null,
  isUpcoming: false,
  isInCollection: view.status == MissingStatus.inCollection,
  release: null,
  wishPage: view.wishPage,
);

List<({double? position, GroupEntry entry})> _inOrder(
  List<({double? position, GroupEntry entry})> books,
) {
  final sorted = [...books];
  mergeSort(
    sorted,
    compare: (a, b) => comparePositions(a.position, b.position),
  );
  return sorted;
}
