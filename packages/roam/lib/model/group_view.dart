import 'package:roam/model/load_problem.dart';
import 'package:roam/model/remote_data.dart';
import 'package:roam/model/store_link.dart';

enum GroupKind { author, narrator, series, genre, publisher }

/// The books that have something in common, such as their author. Libro.fm has only names
/// for that, so the same name written differently is the same group.
final class GroupId {
  const GroupId(this.kind, this.name);
  const GroupId.author(this.name) : kind = GroupKind.author;
  const GroupId.series(this.name) : kind = GroupKind.series;

  final GroupKind kind;

  /// As written for one of its books.
  final String name;

  @override
  bool operator ==(Object other) =>
      other is GroupId && (kind, name) == (other.kind, other.name);

  @override
  int get hashCode => (kind, name).hashCode;
}

/// Whether a page also has the books that the listener doesn't have, which only Hardcover
/// knows. Initial if there is nothing to find out, such as without an account there.
typedef WholeGroup = RemoteData<CatalogSource, LoadProblem>;

/// Where the books of a series or an author are from: the name at Hardcover, and the address
/// of the page there.
typedef CatalogSource = ({String name, String page});

/// The books of a group that the listener has. For a [whole] series or author, also the
/// others.
final class GroupView {
  const GroupView(this.sections, {this.whole = const Initial()});

  final List<GroupSection> sections;
  final WholeGroup whole;
}

/// What the books in a section are, if the page also has those that are missing.
enum SeriesPart {
  main,

  /// Such as novellas between two books.
  others,

  /// What is announced, or only expected.
  upcoming,

  /// Several books of the series in one.
  collections,
}

final class GroupSection {
  const GroupSection(this.entries, {this.series, this.part});

  /// The series of these books, on the page of an author. Null for the others.
  final String? series;

  /// On the page of a whole series. On that of an author, only for [SeriesPart.upcoming].
  final SeriesPart? part;
  final List<GroupEntry> entries;
}

sealed class GroupEntry {
  const factory GroupEntry(String isbn, {String? number}) = OwnBook;

  const GroupEntry._(this.number);

  /// Such as `Book 2`, or null if nobody says.
  final String? number;
}

/// A book in the library.
final class OwnBook extends GroupEntry {
  const OwnBook(this.isbn, {String? number}) : super._(number);

  final String isbn;
}

/// A book on the listener's wishlist at Libro.fm, which they don't have.
final class WishedBook extends GroupEntry {
  const WishedBook({
    required this.isbn,
    required this.title,
    this.authors = '',
    this.coverUrl,
  }) : super._(null);

  final String isbn;
  final String title;

  /// The names of all authors, or empty if they are unknown.
  final String authors;
  final String? coverUrl;

  /// Its address on Libro.fm.
  String get page => storePageOf(isbn);

  Object get _values => (isbn, title, authors, coverUrl);

  @override
  bool operator ==(Object other) =>
      other is WishedBook && _values == other._values;

  @override
  int get hashCode => _values.hashCode;
}

/// A book that the listener doesn't have, in a series or by an author.
final class MissingBook extends GroupEntry {
  const MissingBook({
    required this.id,
    required this.title,
    required this.page,
    required this.storeSearch,
    this.authors = '',
    this.status = MissingStatus.notOwned,
    this.release,
    this.coverUrl,
    this.wishPage,
    String? number,
  }) : super._(number);

  /// The one of Hardcover.
  final int id;
  final String title;

  /// The names of all authors, or empty if they are unknown.
  final String authors;
  final MissingStatus status;

  /// When it comes out, such as `Mar 2, 2027` or `2027`. Null if it is out, or if nobody
  /// knows.
  final String? release;
  final String? coverUrl;

  /// Its address on Libro.fm if it is on the listener's wishlist there, or null.
  final String? wishPage;

  /// Its address on Hardcover.
  final String page;

  /// The address of the page that looks for it on Libro.fm.
  final String storeSearch;
}

enum MissingStatus {
  notOwned,

  /// It is part of another book that the listener has.
  inCollection,

  /// It isn't out yet.
  upcoming,
}
