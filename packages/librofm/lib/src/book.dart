import 'package:collection/collection.dart';

import 'exceptions.dart';
import 'json.dart';
import 'listening_position.dart';

/// An audiobook in the listener's library.
final class Book {
  const Book({
    required this.isbn,
    required this.title,
    this.subtitle,
    this.authors = const [],
    this.narrators = const [],
    this.series,
    this.seriesNumber,
    this.description,
    this.publisher,
    this.publicationDate,
    this.genres = const [],
    this.language,
    this.isAbridged,
    this.coverUrl,
    this.duration,
    this.sizeInBytes,
    this.trackCount,
    this.state,
  });

  factory Book.fromJson(Map<String, Object?> json) {
    final audio = json.optionalObject('audiobook_info') ?? const {};
    final state = json.checked('user_metadata', json.optionalObject);
    return Book(
      isbn: json.id('isbn'),
      title: json.optionalString('title') ?? '',
      subtitle: json.optionalString('subtitle'),
      authors: json.strings('authors'),
      narrators: audio.strings('narrators'),
      series: json.optionalString('series'),
      seriesNumber: json.optionalNumber('series_num'),
      description: json.optionalString('description'),
      publisher: json.optionalString('publisher'),
      publicationDate: json.optionalDate('publication_date'),
      genres: List.unmodifiable([
        if (json['genres'] case final List<Object?> genres)
          for (final genre in genres)
            if (genre case {'name': final String name}) name,
      ]),
      language: audio.optionalString('audio_language'),
      isAbridged: json.optionalBool('abridged'),
      coverUrl: _coverUrl(json.optionalString('cover_url')),
      duration: audio.optionalSeconds('duration'),
      sizeInBytes: audio.optionalInt('size_bytes'),
      trackCount: audio.optionalInt('track_count'),
      state: state == null ? null : BookState.fromJson(state),
    );
  }

  /// Libro.fm's ID for this recording.
  final String isbn;

  /// Empty if Libro.fm doesn't say, so one such book doesn't hide all others.
  final String title;
  final String? subtitle;
  final List<String> authors;
  final List<String> narrators;
  final String? series;

  /// May be fractional.
  final num? seriesNumber;

  /// May contain HTML.
  final String? description;
  final String? publisher;
  final DateTime? publicationDate;
  final List<String> genres;

  /// A language code, such as `eng`.
  final String? language;
  final bool? isAbridged;

  /// Needs no access token.
  final Uri? coverUrl;
  final Duration? duration;
  final int? sizeInBytes;
  final int? trackCount;

  /// What Libro.fm knows about the listener and this book.
  final BookState? state;

  Object get _values => (
    isbn,
    title,
    subtitle,
    series,
    seriesNumber,
    description,
    publisher,
    publicationDate,
    language,
    isAbridged,
    coverUrl,
    duration,
    sizeInBytes,
    trackCount,
    state,
  );

  @override
  bool operator ==(Object other) =>
      other is Book &&
      _values == other._values &&
      const ListEquality<String>().equals(authors, other.authors) &&
      const ListEquality<String>().equals(narrators, other.narrators) &&
      const ListEquality<String>().equals(genres, other.genres);

  @override
  int get hashCode => _values.hashCode;

  @override
  String toString() => 'Book($isbn, $title)';

  /// Covers come without a scheme, such as `//covers.libro.fm/1_1120.jpg`.
  static Uri? _coverUrl(String? value) {
    final url = Uri.tryParse(value ?? '');
    if (url == null || url.host.isEmpty) return null;
    return url.hasScheme ? url : url.replace(scheme: 'https');
  }
}

/// The listener's state of a book.
final class BookState {
  const BookState({
    this.position,
    this.isFinished = false,
    this.isArchived,
    this.addedAt,
    this.listenedAt,
    this.changedAt,
    this.bookmarks,
  });

  /// Throws when a value that is synced can't be read, because taking it for
  /// missing could overwrite the listener's progress.
  factory BookState.fromJson(Map<String, Object?> json) {
    final trackIndex = json.checked('track_index', json.optionalInt);
    final touchedAt = json.checked('last_touched_at', json.optionalDate);
    return BookState(
      position: trackIndex == null
          ? null
          : ListeningPosition(
              trackIndex: trackIndex,
              offset:
                  json.checked('track_seconds', json.optionalSeconds) ??
                  Duration.zero,
            ),
      isFinished: json.checked('finished', json.optionalBool) ?? false,
      isArchived: json.checked('hidden', json.optionalBool),
      addedAt: json.optionalDate('added_at'),
      // Until a book is played, this is when it was added.
      listenedAt: trackIndex == null ? null : touchedAt,
      changedAt: json.checked('changed_at', json.optionalDate),
      bookmarks: _bookmarks(json),
    );
  }

  /// Null rather than only some of them, so none is mistaken for deleted.
  static List<Bookmark>? _bookmarks(Map<String, Object?> json) {
    if (json['bookmarks'] == null) return null;
    try {
      return List.unmodifiable(
        json.objects('bookmarks').map(Bookmark.fromJson),
      );
    } on LibroFmFormatException {
      return null;
    }
  }

  /// Null if the book was never played.
  final ListeningPosition? position;
  final bool isFinished;

  /// Whether the listener archived the book. Null if Libro.fm doesn't say.
  final bool? isArchived;
  final DateTime? addedAt;

  /// Null if the book was never played.
  final DateTime? listenedAt;

  /// When any of this last changed, such as by finishing or hiding the book.
  /// Null if the book was never played.
  final DateTime? changedAt;

  /// Null if Libro.fm doesn't say, or if one of them can't be read.
  final List<Bookmark>? bookmarks;

  Object get _values =>
      (position, isFinished, isArchived, addedAt, listenedAt, changedAt);

  @override
  bool operator ==(Object other) =>
      other is BookState &&
      _values == other._values &&
      const ListEquality<Bookmark>().equals(bookmarks, other.bookmarks);

  @override
  int get hashCode => _values.hashCode;

  @override
  String toString() =>
      'BookState(position: $position, isFinished: $isFinished, '
      'isArchived: $isArchived, listenedAt: $listenedAt, changedAt: $changedAt)';
}

/// A place that the listener saved in one of Libro.fm's own apps. How to save one
/// from here isn't known.
final class Bookmark {
  const Bookmark({
    required this.id,
    required this.position,
    required this.createdAt,
    required this.changedAt,
    this.note,
  });

  factory Bookmark.fromJson(Map<String, Object?> json) {
    Never fail(String key) =>
        throw LibroFmFormatException('"$key" of a bookmark is invalid');
    final createdAt = json.optionalDate('created_at') ?? fail('created_at');
    return Bookmark(
      id: json.id('uuid'),
      position: ListeningPosition(
        trackIndex: json.integer('track_index'),
        offset: json.optionalSeconds('track_seconds') ?? fail('track_seconds'),
      ),
      note: json.optionalString('note'),
      createdAt: createdAt,
      changedAt: json.checked('changed_at', json.optionalDate) ?? createdAt,
    );
  }

  final String id;
  final ListeningPosition position;

  /// Null if the listener didn't write one.
  final String? note;
  final DateTime createdAt;
  final DateTime changedAt;

  Object get _values => (id, position, note, createdAt, changedAt);

  @override
  bool operator ==(Object other) =>
      other is Bookmark && _values == other._values;

  @override
  int get hashCode => _values.hashCode;

  @override
  String toString() => 'Bookmark($id, position: $position)';
}
