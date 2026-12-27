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

/// The books of a group that the listener has.
final class GroupView {
  const GroupView(this.sections);

  final List<GroupSection> sections;
}

final class GroupSection {
  const GroupSection(this.entries, {this.series});

  /// The series of these books, on the page of an author. Null for the others.
  final String? series;
  final List<GroupEntry> entries;
}

final class GroupEntry {
  const GroupEntry(this.isbn, {this.number});

  final String isbn;

  /// Such as `Book 2`, or null if Libro.fm doesn't say.
  final String? number;
}
