import 'package:collection/collection.dart';

import 'book_update.dart';

/// What Libro.fm did with each [BookUpdate], by ISBN.
final class UpdateResult {
  const UpdateResult({required this.updated, required this.ignored});

  /// What Libro.fm saved.
  final Set<String> updated;

  /// What stays as it is in Libro.fm: it has a later change, or the book isn't in the
  /// library. `LibroFmClient.bookState` says which. Sending it again doesn't help.
  final Set<String> ignored;

  @override
  bool operator ==(Object other) =>
      other is UpdateResult &&
      const SetEquality<String>().equals(updated, other.updated) &&
      const SetEquality<String>().equals(ignored, other.ignored);

  @override
  int get hashCode => Object.hash(updated.length, ignored.length);

  @override
  String toString() => 'UpdateResult(updated: $updated, ignored: $ignored)';
}
