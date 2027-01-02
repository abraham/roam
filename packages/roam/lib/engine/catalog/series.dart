import 'package:collection/collection.dart';
import 'package:hardcover/hardcover.dart';
import 'package:roam/engine/catalog/match.dart';
import 'package:roam/engine/catalog/missing.dart';
import 'package:roam/engine/database/database.dart';
import 'package:roam/model/fold.dart';
import 'package:roam/model/group_names.dart';
import 'package:roam/model/group_view.dart';

/// Finds out which series of Hardcover the one called [name] is, by where [books] are
/// there. Those are its books in the library, and [places] has all by ISBN.
///
/// A book can be in several, such as "Mistborn" and the "Cosmere". Null if none of them
/// has a similar name, or the same number for any of the books.
int? findSeries(
  String name,
  List<StoredBook> books,
  Map<String, List<StoredPlace>> places,
) {
  final found = <int, ({int likeness, int sameNumber, int count, int place})>{};
  for (final book in books) {
    for (final (index, place)
        in (places[book.isbn] ?? const <StoredPlace>[]).indexed) {
      final before = found[place.seriesId];
      final isSameNumber =
          !place.isCompilation &&
          place.position != null &&
          place.position == book.seriesNumber;
      found[place.seriesId] = (
        likeness: _likeness(name, place.name),
        sameNumber: (before?.sameNumber ?? 0) + (isSameNumber ? 1 : 0),
        count: (before?.count ?? 0) + 1,
        place: before == null || index < before.place ? index : before.place,
      );
    }
  }
  final sorted =
      [
        for (final MapEntry(key: id, value: series) in found.entries)
          if (series.likeness > 0 || series.sameNumber > 0)
            (id: id, series: series),
      ]..sort((a, b) {
        final (series, other) = (a.series, b.series);
        for (final order in [
          other.likeness.compareTo(series.likeness),
          other.sameNumber.compareTo(series.sameNumber),
          other.count.compareTo(series.count),
          series.place.compareTo(other.place),
        ]) {
          if (order != 0) return order;
        }
        return a.id.compareTo(b.id);
      });
  return sorted.firstOrNull?.id;
}

/// 2 for the same name, 1 if one of them only says more, and 0 for another one.
int _likeness(String name, String other) {
  if (groupKey(GroupKind.series, name) == groupKey(GroupKind.series, other)) {
    return 2;
  }
  Set<String> words(String name) =>
      fold(name).split(' ').toSet()..removeAll(_sayNothing);
  final (a, b) = (words(name), words(other));
  if (a.isEmpty || b.isEmpty) return 0;
  return a.containsAll(b) || b.containsAll(a) ? 1 : 0;
}

const _sayNothing = {'the', 'a', 'and', 'of', 'series', 'saga', 'trilogy', ''};

/// Puts the books of the listener into all books of a [series] of Hardcover.
///
/// [group] are those that Libro.fm says are in it. Others of the [library] can be too, by
/// what Hardcover says: [matches] and [places] have that by ISBN.
///
/// Of what the listener doesn't have, this leaves out collections, and the side stories that
/// aren't worth showing, unless they are in [wishes], which is from [findWishes].
List<GroupSection> seriesSections(
  int seriesId,
  HardcoverSeries series, {
  required List<StoredBook> group,
  required List<StoredBook> library,
  required Map<String, StoredMatch> matches,
  required Map<String, List<StoredPlace>> places,
  required DateTime now,
  Map<int, String> wishes = const {},
}) {
  final entries = <int, SeriesEntry>{};
  final collections = <int, SeriesEntry>{};
  for (final entry in [...series.books, ...series.compilations]) {
    // The same book can be there twice.
    (_isCollection(entry) ? collections : entries).putIfAbsent(
      entry.book.id,
      () => entry,
    );
  }

  final parts = {
    for (final part in SeriesPart.values)
      part: <({double? position, GroupEntry entry})>[],
  };
  final own = <int, List<StoredBook>>{};
  final ownCollections = <SeriesEntry>[];
  final isInGroup = {for (final book in group) book.isbn};
  for (final book in library) {
    final match = matches[book.isbn];
    final id = match?.bookId;
    final place = places[book.isbn]?.firstWhereOrNull(
      (place) => place.seriesId == seriesId,
    );
    if (id == null || !entries.containsKey(id)) {
      if (collections[id] != null || (place?.isCompilation ?? false)) {
        final collection = collections[id];
        if (collection != null) ownCollections.add(collection);
        parts[SeriesPart.collections]!.add((
          position: collection?.position ?? place?.position,
          entry: OwnBook(book.isbn, number: _numberOf(collection)),
        ));
        continue;
      }
      if (place == null && !isInGroup.contains(book.isbn)) continue;
    }
    final entry =
        entries[id] ??
        // Another edition that Hardcover has as a book of its own.
        entries.values.firstWhereOrNull(
          (entry) =>
              entry.position != null && entry.position == place?.position,
        ) ??
        // Unless the listener said that it is another one.
        (match != null && match.isChosen
            ? null
            : entries[matchBook(
                title: book.title,
                subtitle: book.subtitle,
                authors: book.authors,
                byIsbn: null,
                candidates: entries.values.map((entry) => entry.book),
              )?.id]);
    if (entry != null) {
      (own[entry.book.id] ??= []).add(book);
      continue;
    }
    // Hardcover doesn't have it there, so this is what Libro.fm says.
    final position = place?.position ?? book.seriesNumber?.toDouble();
    parts[isMain(position) ? SeriesPart.main : SeriesPart.others]!.add((
      position: position,
      entry: OwnBook(book.isbn, number: numberText(position)),
    ));
  }

  final mostReaders = mostReadersOf(entries.values.map((e) => e.book));
  for (final entry in entries.values) {
    final SeriesEntry(:position, :book) = entry;
    final part = isMain(position) ? SeriesPart.main : SeriesPart.others;
    final owned = own[book.id];
    if (owned != null) {
      parts[part]!.addAll([
        for (final book in owned)
          (
            position: position,
            entry: OwnBook(book.isbn, number: _numberOf(entry)),
          ),
      ]);
      continue;
    }
    final (:isUpcoming, :release) = releaseOf(
      book,
      position: position,
      now: now,
    );
    if (!isMain(position) &&
        !wishes.containsKey(book.id) &&
        !isWorthShowing(
          book,
          mostReaders: mostReaders,
          isUpcoming: isUpcoming,
        )) {
      continue;
    }
    parts[isUpcoming ? SeriesPart.upcoming : part]!.add((
      position: position,
      entry: missingBook(
        book,
        number: _numberOf(entry),
        isUpcoming: isUpcoming,
        isInCollection: ownCollections.any(
          (other) => covers(other.label, position),
        ),
        release: release,
        wishPage: wishes[book.id],
      ),
    ));
  }
  for (final books in parts.values) {
    mergeSort(
      books,
      compare: (a, b) => comparePositions(a.position, b.position),
    );
  }
  return [
    for (final MapEntry(key: part, value: books) in parts.entries)
      if (books.isNotEmpty)
        GroupSection([for (final book in books) book.entry], part: part),
  ];
}

/// Some of these aren't marked otherwise.
bool _isCollection(SeriesEntry entry) =>
    entry.isCompilation ||
    (!isMain(entry.position) && severalNumbers.hasMatch(entry.label ?? ''));

String? _numberOf(SeriesEntry? entry) => switch (entry?.label) {
  final label? when severalNumbers.hasMatch(label) =>
    'Books ${label.replaceAll('-', '–')}',
  _ => numberText(entry?.position),
};
