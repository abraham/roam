import 'package:collection/collection.dart';
import 'package:hardcover/hardcover.dart';
import 'package:librofm/librofm.dart' show LibroFmStore;
import 'package:roam/engine/catalog/match.dart';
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
/// Of what the listener doesn't have, this leaves out what is only in the way: collections,
/// and side stories that hardly anyone has or that aren't an audiobook.
List<GroupSection> seriesSections(
  int seriesId,
  HardcoverSeries series, {
  required List<StoredBook> group,
  required List<StoredBook> library,
  required Map<String, StoredMatch> matches,
  required Map<String, List<StoredPlace>> places,
  required DateTime now,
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
    parts[_isMain(position) ? SeriesPart.main : SeriesPart.others]!.add((
      position: position,
      entry: OwnBook(book.isbn, number: _number(position)),
    ));
  }

  final fewReaders =
      entries.values.fold(
        0,
        (most, entry) =>
            entry.book.readerCount > most ? entry.book.readerCount : most,
      ) /
      _fewReaders;
  for (final entry in entries.values) {
    final SeriesEntry(:position, :book) = entry;
    final isMain = _isMain(position);
    final part = isMain ? SeriesPart.main : SeriesPart.others;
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
    final (:isUpcoming, :release) = _release(entry, now);
    if (!isMain &&
        (book.readerCount < fewReaders ||
            (book.audioIsbns.isEmpty && !isUpcoming))) {
      continue;
    }
    parts[isUpcoming ? SeriesPart.upcoming : part]!.add((
      position: position,
      entry: MissingBook(
        id: book.id,
        title: book.title.isEmpty ? 'Untitled' : book.title,
        authors: book.authors.map((author) => author.name).join(', '),
        number: _numberOf(entry),
        status: isUpcoming
            ? MissingStatus.upcoming
            : ownCollections.any((other) => _covers(other.label, position))
            ? MissingStatus.inCollection
            : MissingStatus.notOwned,
        release: release,
        coverUrl: book.coverUrl?.toString(),
        page: '${book.page}',
        storeSearch:
            '${LibroFmStore.searchPage([book.title, ?book.authors.firstOrNull?.name].join(' '))}',
      ),
    ));
  }
  for (final books in parts.values) {
    mergeSort(
      books,
      compare: (a, b) => switch ((a.position, b.position)) {
        (final a?, final b?) => a.compareTo(b),
        (null, null) => 0,
        (null, _) => 1,
        (_, null) => -1,
      },
    );
  }
  return [
    for (final MapEntry(key: part, value: books) in parts.entries)
      if (books.isNotEmpty)
        GroupSection([for (final book in books) book.entry], part: part),
  ];
}

/// A side story has at least one reader for every 200 of the most popular book. Others
/// are mostly halves of a book, translations, and mistakes.
const _fewReaders = 200;

/// Hardcover counts these as the books of the series too.
bool _isMain(double? position) =>
    position != null && position >= 1 && position == position.roundToDouble();

/// Several numbers, such as `1-3` or `1, 2, 5`. Some of these aren't marked otherwise.
final _several = RegExp(r'\d\s*[-–,]\s*\d');

bool _isCollection(SeriesEntry entry) =>
    entry.isCompilation ||
    (!_isMain(entry.position) && _several.hasMatch(entry.label ?? ''));

/// Whether a collection such as `1-3, 5` has the book at [position].
bool _covers(String? label, double? position) {
  if (label == null || position == null) return false;
  for (final part in label.split(',')) {
    final ends = [
      for (final end in part.split(RegExp('[-–]'))) double.tryParse(end.trim()),
    ];
    switch (ends) {
      case [final only?] when only == position:
        return true;
      // The stories between two books aren't always in it.
      case [final first?, final last?]
          when first <= position &&
              position <= last &&
              position == position.roundToDouble():
        return true;
    }
  }
  return false;
}

String? _numberOf(SeriesEntry? entry) => switch (entry?.label) {
  final label? when _several.hasMatch(label) =>
    'Books ${label.replaceAll('-', '–')}',
  _ => _number(entry?.position),
};

String? _number(double? position) =>
    position == null ? null : 'Book ${formatNumber(position)}';

/// Whether a book isn't out yet, and when it will be if that is known.
({bool isUpcoming, String? release}) _release(SeriesEntry entry, DateTime now) {
  final HardcoverBook(:releaseDate, :releaseYear, :audioIsbns) = entry.book;
  if (releaseDate != null) {
    final today = DateTime.utc(now.year, now.month, now.day);
    if (!releaseDate.isAfter(today)) return (isUpcoming: false, release: null);
    final DateTime(:year, :month, :day) = releaseDate;
    // January 1 is what Hardcover has if only the year is known.
    final isOnlyYear = month == 1 && day == 1;
    return (
      isUpcoming: true,
      release: isOnlyYear ? '$year' : '${_months[month - 1]} $day, $year',
    );
  }
  if (releaseYear != null) {
    return releaseYear > now.year
        ? (isUpcoming: true, release: '$releaseYear')
        : (isUpcoming: false, release: null);
  }
  // Such as "The Winds of Winter".
  return (
    isUpcoming: _isMain(entry.position) && audioIsbns.isEmpty,
    release: null,
  );
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
