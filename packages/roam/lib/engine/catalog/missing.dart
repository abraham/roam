import 'package:hardcover/hardcover.dart';
import 'package:librofm/librofm.dart' show LibroFmStore;
import 'package:roam/engine/catalog/match.dart';
import 'package:roam/engine/database/database.dart';
import 'package:roam/model/group_names.dart';
import 'package:roam/model/group_view.dart';
import 'package:roam/model/store_link.dart';

/// Whether a book that the listener doesn't have is worth showing: it has an audiobook, or
/// isn't out yet, and at least one reader for every 200 of the most popular one, which has
/// [mostReaders]. With [isMainBook], a series would have a gap without it. Hardcover
/// doesn't know all audiobooks, so then only comics need one.
///
/// Others are mostly halves of a book, translations, stories in an anthology, and mistakes.
bool isWorthShowing(
  HardcoverBook book, {
  required int mostReaders,
  required bool isUpcoming,
  bool isMainBook = false,
}) =>
    book.readerCount >= mostReaders / 200 &&
    (book.audioIsbns.isNotEmpty ||
        isUpcoming ||
        isMainBook && book.kind != BookKind.graphicNovel);

int mostReadersOf(Iterable<HardcoverBook> books) => books.fold(
  0,
  (most, book) => book.readerCount > most ? book.readerCount : most,
);

/// Which of [books] are on the wishlist: the address of each on Libro.fm, by its ID at
/// Hardcover.
Map<int, String> findWishes(
  List<StoredWish> wishlist,
  Iterable<HardcoverBook> books,
) => {
  for (final (:isbn, :title, :authors, coverUrl: _) in wishlist)
    if (matchBook(
          title: title,
          subtitle: null,
          authors: authors,
          byIsbn: books.where((b) => b.audioIsbns.contains(isbn)).firstOrNull,
          candidates: books,
        )
        case final book?)
      book.id: storePageOf(isbn),
};

MissingBook missingBook(
  HardcoverBook book, {
  required String? number,
  required bool isUpcoming,
  required bool isInCollection,
  required String? release,
  required String? wishPage,
}) => MissingBook(
  id: book.id,
  title: book.title.isEmpty ? 'Untitled' : book.title,
  authors: book.authors.map((author) => author.name).join(', '),
  number: number,
  status: isUpcoming
      ? MissingStatus.upcoming
      : isInCollection
      ? MissingStatus.inCollection
      : MissingStatus.notOwned,
  release: release,
  coverUrl: book.coverUrl?.toString(),
  wishPage: wishPage,
  page: '${book.page}',
  storeSearch:
      '${LibroFmStore.searchPage([book.title, ?book.authors.firstOrNull?.name].join(' '))}',
);

/// Hardcover counts these as the books of the series too.
bool isMain(double? position) =>
    position != null && position >= 1 && position == position.roundToDouble();

/// Several numbers, such as `1-3` or `1, 2, 5`.
final severalNumbers = RegExp(r'\d\s*[-–,]\s*\d');

/// Whether a collection such as `1-3, 5` has the book at [position].
bool covers(String? label, double? position) {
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

String? numberText(double? position) =>
    position == null ? null : 'Book ${formatNumber(position)}';

/// For books in the order of a series. The ones without a place are last.
int comparePositions(double? a, double? b) => switch ((a, b)) {
  (final a?, final b?) => a.compareTo(b),
  (null, null) => 0,
  (null, _) => 1,
  (_, null) => -1,
};

/// Whether a book isn't out yet, and when it will be if that is known. [position] is the
/// one in its series.
({bool isUpcoming, String? release}) releaseOf(
  HardcoverBook book, {
  required double? position,
  required DateTime now,
}) {
  final HardcoverBook(:releaseDate, :releaseYear, :audioIsbns) = book;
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
  return (isUpcoming: isMain(position) && audioIsbns.isEmpty, release: null);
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
