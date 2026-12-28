import 'package:roam/model/load_problem.dart';
import 'package:roam/model/remote_data.dart';

/// A book of Hardcover that one in the library could be.
final class CatalogBook {
  const CatalogBook({
    required this.id,
    required this.title,
    required this.page,
    this.authors = '',
    this.about = '',
    this.coverUrl,
  });

  final int id;
  final String title;

  /// The names of all authors, or empty if they are unknown.
  final String authors;

  /// What tells it from others with the same title, such as
  /// `2006, Mistborn, book 1, 9120 readers`.
  final String about;
  final String? coverUrl;

  /// Its address on Hardcover.
  final String page;
}

/// What a book in the library could be at Hardcover, and what Roam takes it for.
final class MatchChoices {
  const MatchChoices(this.books, {this.current, this.isChosen = false});

  /// The [current] one is first.
  final List<CatalogBook> books;

  /// The ID of the one that it is now, or null for none.
  final int? current;

  /// Whether the listener said so.
  final bool isChosen;
}

typedef MatchSearch = RemoteData<MatchChoices, LoadProblem>;
