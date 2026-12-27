import 'package:libroam/engine/database/database.dart';

/// What the database could have, for tests that care about little of it.
StoredBook storedBook({
  String isbn = '1',
  String title = 'One',
  List<String> authors = const [],
  List<String> narrators = const [],
  String? series,
  num? seriesNumber,
  Duration? duration,
  StoredProgress? progress,
  int speed = 100,
}) => StoredBook(
  isbn: isbn,
  title: title,
  subtitle: null,
  authors: authors,
  narrators: narrators,
  series: series,
  seriesNumber: seriesNumber,
  coverUrl: null,
  color: null,
  duration: duration,
  download: null,
  progress: progress,
  speed: speed,
  hasOwnSpeed: false,
  isArchived: false,
);

/// Libro.fm has it, and it changed at [at].
StoredProgress storedProgress({
  required DateTime at,
  int track = 0,
  Duration? time,
  Duration? duration,
  bool isFinished = false,
  DateTime? movedAt,
}) => StoredProgress(
  position: (track: track, offset: Duration.zero),
  time: time,
  duration: duration,
  listenedAt: at,
  changedAt: at,
  isFinished: isFinished,
  isSynced: true,
  isBeforeSync: false,
  movedAt: movedAt,
  isFinishNew: false,
  wantsHidden: null,
);
