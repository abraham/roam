import 'package:hardcover/hardcover.dart'
    show HardcoverAuthor, HardcoverBook, HardcoverSeries;
import 'package:roam/model/download_state.dart';
import 'package:roam/model/load_problem.dart';

typedef StoredAccount = ({String id, String email});

/// What the library shows of a book.
final class StoredBook {
  const StoredBook({
    required this.isbn,
    required this.title,
    required this.subtitle,
    required this.authors,
    required this.narrators,
    required this.series,
    required this.seriesNumber,
    required this.coverUrl,
    required this.color,
    required this.duration,
    required this.download,
    required this.progress,
    required this.speed,
    required this.hasOwnSpeed,
    required this.isArchived,
  });

  final String isbn;
  final String title;
  final String? subtitle;
  final List<String> authors;
  final List<String> narrators;
  final String? series;
  final num? seriesNumber;
  final String? coverUrl;

  /// From the cover, once it was downloaded.
  final int? color;

  /// According to Libro.fm.
  final Duration? duration;
  final StoredDownload? download;
  final StoredProgress? progress;

  /// How fast to play it, in percent.
  final int speed;

  /// Whether [speed] is only of this book.
  final bool hasOwnSpeed;

  /// By the listener, on any device. Libro.fm calls that hidden.
  final bool isArchived;
}

/// The rest of what is known about a book.
final class StoredDetails {
  const StoredDetails({
    required this.subtitle,
    required this.narrators,
    required this.genres,
    required this.series,
    required this.seriesNumber,
    required this.duration,
    required this.publisher,
    required this.publishedAt,
    required this.description,
  });

  final String? subtitle;
  final List<String> narrators;
  final List<String> genres;
  final String? series;
  final num? seriesNumber;
  final Duration? duration;
  final String? publisher;
  final DateTime? publishedAt;

  /// HTML.
  final String? description;
}

/// A book on the wishlist.
typedef StoredWish = ({
  String isbn,
  String title,
  List<String> authors,
  String? coverUrl,
});

enum DownloadStatus { queued, done, failed }

typedef StoredDownload = ({
  DownloadStatus status,

  /// Of a failed download.
  DownloadProblem? problem,

  /// Tells whether a partial file is of what the server has now.
  String? validator,

  /// The name of the finished file.
  String? file,
});

/// A position the way Libro.fm stores it: a track, counted from zero, and the
/// time since its start.
typedef StoredPosition = ({int track, Duration offset});

/// Where the listener is in a book, and what Libro.fm knows about it.
///
/// Every field is required, since some of this exists nowhere else, and one that is
/// forgotten would be lost silently.
final class StoredProgress {
  const StoredProgress({
    required this.position,
    required this.time,
    required this.duration,
    required this.listenedAt,
    required this.changedAt,
    required this.isFinished,
    required this.isSynced,
    required this.isBeforeSync,
    required this.movedAt,
    required this.isFinishNew,
    required this.wantsHidden,
  });

  /// Of a book that nobody has played, when something else about it changed.
  const StoredProgress.unplayed(DateTime changedAt)
    : this(
        position: (track: 0, offset: Duration.zero),
        time: null,
        duration: null,
        listenedAt: changedAt,
        changedAt: changedAt,
        isFinished: false,
        isSynced: false,
        isBeforeSync: false,
        movedAt: null,
        isFinishNew: false,
        wantsHidden: null,
      );

  final StoredPosition position;

  /// The position as time in the whole book, which also works after its tracks
  /// were removed with the download. Null if the tracks were never known, or don't
  /// have the position.
  final Duration? time;

  /// Of the whole book, as far as [time] is about it.
  final Duration? duration;
  final DateTime listenedAt;

  /// When any of this last changed, which decides between two devices.
  final DateTime changedAt;
  final bool isFinished;

  /// Whether Libro.fm has it.
  final bool isSynced;

  /// Saved without knowing the position in Libro.fm, so that one can be further
  /// along although it is older.
  final bool isBeforeSync;

  /// When the position itself changed, unlike [changedAt] not by marking the book as
  /// finished. Null if nobody has played it yet.
  final DateTime? movedAt;

  /// Whether the listener changed [isFinished] since Libro.fm heard about it.
  final bool isFinishNew;

  /// Whether the listener archived the book, or brought it back, since Libro.fm heard
  /// about it. Null if they did neither.
  final bool? wantsHidden;

  /// Null leaves a value as it is. What can be null itself is replaced by a function, so
  /// that `() => null` clears it.
  StoredProgress copyWith({
    StoredPosition? position,
    Duration? Function()? time,
    Duration? Function()? duration,
    DateTime? listenedAt,
    DateTime? changedAt,
    bool? isFinished,
    bool? isSynced,
    bool? isBeforeSync,
    DateTime? Function()? movedAt,
    bool? isFinishNew,
    bool? Function()? wantsHidden,
  }) => StoredProgress(
    position: position ?? this.position,
    time: time == null ? this.time : time(),
    duration: duration == null ? this.duration : duration(),
    listenedAt: listenedAt ?? this.listenedAt,
    changedAt: changedAt ?? this.changedAt,
    isFinished: isFinished ?? this.isFinished,
    isSynced: isSynced ?? this.isSynced,
    isBeforeSync: isBeforeSync ?? this.isBeforeSync,
    movedAt: movedAt == null ? this.movedAt : movedAt(),
    isFinishNew: isFinishNew ?? this.isFinishNew,
    wantsHidden: wantsHidden == null ? this.wantsHidden : wantsHidden(),
  );
}

/// A change that Libro.fm doesn't have yet.
final class UnsyncedProgress {
  const UnsyncedProgress({
    required this.isbn,
    required this.position,
    required this.changedAt,
    required this.listenedAt,
    required this.isHidden,
    required this.movedAt,
    required this.isFinished,
  });

  final String isbn;
  final StoredPosition position;
  final DateTime changedAt;

  /// What to tell Libro.fm about when the listener was there. Archiving a book isn't
  /// listening to it.
  final DateTime listenedAt;
  final bool isHidden;

  /// If it isn't [changedAt], Libro.fm can have a newer position.
  final DateTime? movedAt;

  /// Null if the listener didn't change it.
  final bool? isFinished;
}

enum BookmarkKind {
  /// Made on this device, and nowhere else.
  own,

  /// Made in one of Libro.fm's apps.
  libroFm,

  /// Where the sleep timer paused. Each book has at most one.
  sleepStop,
}

/// Every field is required, as in [StoredProgress].
final class StoredBookmark {
  const StoredBookmark({
    required this.id,
    required this.isbn,
    required this.kind,
    required this.position,
    required this.time,
    required this.chapterTitle,
    required this.note,
    required this.createdAt,
    required this.changedAt,
    required this.isEdited,
    required this.isDeleted,
  });

  final String id;
  final String isbn;
  final BookmarkKind kind;
  final StoredPosition position;

  /// The position in the whole book, and the title of its chapter, which also work
  /// after the tracks were removed with the download. Null if they aren't known.
  final Duration? time;
  final String? chapterTitle;
  final String note;
  final DateTime createdAt;

  /// For one of Libro.fm, when it changed there. Changing it here leaves that, to notice
  /// when it changes there again.
  final DateTime changedAt;

  /// Whether the listener changed one of Libro.fm on this device.
  final bool isEdited;

  /// Only for one of Libro.fm, which would come back otherwise.
  final bool isDeleted;

  /// The same as [StoredProgress.copyWith], for what can change.
  StoredBookmark copyWith({
    Duration? Function()? time,
    String? Function()? chapterTitle,
    String? note,
    bool? isEdited,
    bool? isDeleted,
  }) => StoredBookmark(
    id: id,
    isbn: isbn,
    kind: kind,
    position: position,
    time: time == null ? this.time : time(),
    chapterTitle: chapterTitle == null ? this.chapterTitle : chapterTitle(),
    note: note ?? this.note,
    createdAt: createdAt,
    changedAt: changedAt,
    isEdited: isEdited ?? this.isEdited,
    isDeleted: isDeleted ?? this.isDeleted,
  );
}

/// The book of Hardcover that one in the library is, or null if it wasn't found.
typedef StoredMatch = ({
  int? bookId,
  DateTime checkedAt,

  /// Whether the listener said so.
  bool isChosen,
});

/// Where a book is in a series of Hardcover.
typedef StoredPlace = ({
  int seriesId,
  String name,
  double? position,

  /// Whether the book has several books of the series in it.
  bool isCompilation,
});

/// A series of Hardcover, or null if it doesn't exist there.
typedef StoredSeries = ({HardcoverSeries? series, DateTime checkedAt});

/// An author of Hardcover with the most popular books, or null if there is none.
typedef StoredAuthor = ({
  ({HardcoverAuthor author, List<HardcoverBook> books})? found,
  DateTime checkedAt,
});

typedef StoredTrack = ({Duration duration, String? chapterTitle});

typedef StoredFile = ({String isbn, String? file, int? bytes});

/// How asking Libro.fm for the library went the last time.
typedef StoredRefresh = ({
  DateTime? updatedAt,
  DateTime? failedAt,
  LoadProblem? problem,
});
