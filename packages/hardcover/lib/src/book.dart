import 'json.dart';

/// What kind of book something is, by Hardcover's IDs. Roam saves these by name.
enum BookKind {
  book(1),
  novella(2),
  shortStory(3),
  graphicNovel(4),
  fanFiction(5),
  researchPaper(6),
  poetry(7),
  collection(8),
  webNovel(9),
  lightNovel(10),

  /// One that didn't exist when this was written.
  other(null);

  const BookKind(this._id);

  final int? _id;

  static BookKind _of(int? id) =>
      values.firstWhere((kind) => kind._id == id, orElse: () => other);
}

/// Who wrote a book.
final class HardcoverAuthor {
  const HardcoverAuthor({required this.id, required this.name});

  factory HardcoverAuthor.fromJson(Json json) =>
      HardcoverAuthor(id: json.integer('id'), name: json.string('name'));

  final int id;
  final String name;

  /// Their page on Hardcover, also after the name changes.
  Uri get page => Uri.parse('https://hardcover.app/id/author/$id');
}

/// A series that a book belongs to, and where.
final class SeriesPlace {
  const SeriesPlace({
    required this.seriesId,
    required this.name,
    this.position,
    this.isCompilation = false,
  });

  /// Null if the series is missing.
  static SeriesPlace? _fromJson(Json json) {
    final series = json.optionalObject('series');
    if (series == null) return null;
    return SeriesPlace(
      seriesId: series.integer('id'),
      name: series.string('name'),
      position: json.optionalDouble('position'),
      isCompilation: json['compilation'] == true,
    );
  }

  final int seriesId;
  final String name;

  /// Such as 1.5 for a novella between two books. For a compilation, the one of its
  /// first book.
  final double? position;

  /// Whether the book has several books of the series in it.
  final bool isCompilation;
}

/// A book, whatever its edition: the audiobook and the paperback are the same one.
final class HardcoverBook {
  const HardcoverBook({
    required this.id,
    required this.title,
    this.subtitle,
    this.authors = const [],
    this.kind = BookKind.book,
    this.isCompilation = false,
    this.series = const [],
    this.releaseDate,
    this.releaseYear,
    this.coverUrl,
    this.audioCoverUrl,
    this.audioIsbns = const [],
    this.readerCount = 0,
  });

  factory HardcoverBook.fromJson(Json json) => HardcoverBook(
    id: json.integer('id'),
    title: json.optionalString('title') ?? '',
    subtitle: json.optionalString('subtitle'),
    authors: List.unmodifiable([
      for (final contribution in json.objects('contributions'))
        if (contribution.optionalObject('author') case final author?)
          HardcoverAuthor.fromJson(author),
    ]),
    kind: BookKind._of(json.optionalInt('book_category_id')),
    isCompilation: json['compilation'] == true,
    series: List.unmodifiable(
      json.objects('book_series').map(SeriesPlace._fromJson).nonNulls,
    ),
    releaseDate: json.optionalDay('release_date'),
    releaseYear: json.optionalInt('release_year'),
    coverUrl: json.optionalObject('image')?.optionalSecureUrl('url'),
    audioCoverUrl: json
        .objects('audio_covers')
        .map((edition) => _square(edition.optionalObject('image')))
        .nonNulls
        .firstOrNull,
    audioIsbns: List.unmodifiable({
      for (final edition in json.objects('audiobooks'))
        edition.string('isbn_13'),
    }),
    readerCount: json.optionalInt('users_count') ?? 0,
  );

  /// The address of an image that is as wide as it is high, and not tiny. Many of the
  /// audiobooks have the cover of the paperback, or one of 98 pixels.
  static Uri? _square(Json? image) =>
      switch ((image?.optionalInt('width'), image?.optionalInt('height'))) {
        (final width?, final height?)
            when width >= 300 && (width - height).abs() <= width / 20 =>
          image!.optionalSecureUrl('url'),
        _ => null,
      };

  final int id;

  /// Empty if Hardcover doesn't know it.
  final String title;
  final String? subtitle;

  /// Without narrators, translators, and others.
  final List<HardcoverAuthor> authors;
  final BookKind kind;

  /// Whether it has several books in it.
  final bool isCompilation;

  /// The most important one first.
  final List<SeriesPlace> series;

  /// Can be in the future.
  final DateTime? releaseDate;

  /// Can be known without [releaseDate].
  final int? releaseYear;

  /// Uploaded by the people who use Hardcover.
  final Uri? coverUrl;

  /// The square one of its most popular audiobook that has one.
  final Uri? audioCoverUrl;

  /// The ISBN-13s of its audiobooks, with the most popular first. There can be several,
  /// such as for other countries, languages, and CDs. Hardcover doesn't know all of them.
  final List<String> audioIsbns;

  /// How many people have it in their library on Hardcover. Of two books that look the
  /// same, the one with more is usually the right one.
  final int readerCount;

  /// Its page on Hardcover, also after its title changes.
  Uri get page => Uri.parse('https://hardcover.app/id/book/$id');
}
