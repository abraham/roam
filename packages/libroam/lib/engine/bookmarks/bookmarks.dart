import 'package:libroam/engine/database/database.dart';
import 'package:libroam/engine/report.dart';
import 'package:libroam/engine/track_timeline.dart';
import 'package:libroam/model/bookmark_view.dart';
import 'package:libroam/model/messages.dart';
import 'package:librofm/librofm.dart';

/// The places in books that the listener saved.
///
/// Those of Libro.fm's own apps are copied, but nothing is sent back, since how to do
/// that isn't known. So whatever changes here stays on this device.
final class Bookmarks {
  Bookmarks(this._emit, {required this._database});

  final void Function(EngineEvent) _emit;
  final AppDatabase _database;

  void open(String isbn) => _emit(
    BookmarksLoaded(isbn, [
      ..._views(isbn, isSleepStop: true),
      ..._views(isbn, isSleepStop: false),
    ]),
  );

  Iterable<BookmarkView> _views(String isbn, {required bool isSleepStop}) => [
    for (final bookmark in _database.readBookmarks(isbn))
      if (!bookmark.isDeleted &&
          (bookmark.kind == BookmarkKind.sleepStop) == isSleepStop)
        BookmarkView(
          id: bookmark.id,
          chapter:
              bookmark.chapterTitle ?? 'Track ${bookmark.position.track + 1}',
          offset: bookmark.position.offset,
          time: bookmark.time,
          createdAt: bookmark.createdAt,
          note: bookmark.note,
          isSleepStop: isSleepStop,
        ),
  ];

  void add(AddBookmark command) {
    final AddBookmark(:id, :isbn, :position) = command;
    var isSaved = false;
    try {
      isSaved = _add(id, isbn, position, BookmarkKind.own);
    } catch (error, stack) {
      // Such as when the disk is full. The listener waits for an answer.
      report(error, stack);
    }
    if (!isSaved) _emit(BookmarkNotSaved(id));
  }

  /// Replaces the one before.
  void addSleepStop(SaveSleepStop command) => _add(
    'sleep-${command.isbn}',
    command.isbn,
    command.position,
    BookmarkKind.sleepStop,
  );

  bool _add(String id, String isbn, Duration time, BookmarkKind kind) {
    // Nothing can tell which track it is without the download.
    if (_database.readBook(isbn)?.download?.file == null) return false;
    final tracks = _database.readTracks(isbn);
    final position = TrackTimeline([for (final track in tracks) track.duration])
        .toTrack(time);
    final now = DateTime.now();
    _database.writeBookmarks([
      (
        id: id,
        isbn: isbn,
        kind: kind,
        position: position,
        time: time,
        chapterTitle: tracks.elementAtOrNull(position.track)?.chapterTitle,
        note: '',
        createdAt: now,
        changedAt: now,
        isEdited: false,
        isDeleted: false,
      ),
    ]);
    open(isbn);
    return true;
  }

  void edit(EditBookmark command) {
    final bookmark = _database.readBookmark(command.id);
    if (bookmark == null || bookmark.note == command.note) return;
    _database.writeBookmarks([_changed(bookmark, note: command.note)]);
    open(bookmark.isbn);
  }

  void delete(String id) {
    final bookmark = _database.readBookmark(id);
    if (bookmark == null) return;
    bookmark.kind == BookmarkKind.libroFm
        ? _database.writeBookmarks([_changed(bookmark, isDeleted: true)])
        : _database.writeBookmarks([], gone: [id]);
    open(bookmark.isbn);
  }

  static StoredBookmark _changed(
    StoredBookmark bookmark, {
    String? note,
    bool isDeleted = false,
  }) => (
    id: bookmark.id,
    isbn: bookmark.isbn,
    kind: bookmark.kind,
    position: bookmark.position,
    time: bookmark.time,
    chapterTitle: bookmark.chapterTitle,
    note: note ?? bookmark.note,
    createdAt: bookmark.createdAt,
    // Stays the one of Libro.fm, to notice when it changes there again.
    changedAt: bookmark.changedAt,
    isEdited: true,
    isDeleted: isDeleted,
  );

  /// Takes over what changed in Libro.fm. A change there replaces one that was made
  /// here. Has to get all bookmarks of each book, by ISBN.
  void import(Map<String, List<Bookmark>> all) {
    final known = <String, Map<String, StoredBookmark>>{};
    for (final bookmark in _database.readBookmarks()) {
      if (bookmark.kind != BookmarkKind.libroFm) continue;
      (known[bookmark.isbn] ??= {})[bookmark.id] = bookmark;
    }
    final changed = <StoredBookmark>[];
    final gone = <String>[];
    final books = <String>{};
    for (final MapEntry(key: isbn, value: remote) in all.entries) {
      final local = known[isbn] ?? {};
      final places = _Places(_database, isbn);
      for (final bookmark in remote) {
        final before = local.remove(bookmark.id);
        if (before != null && !bookmark.changedAt.isAfter(before.changedAt)) {
          continue;
        }
        changed.add(_imported(isbn, bookmark, places));
        books.add(isbn);
      }
      for (final bookmark in local.values) {
        // The note that the listener wrote here isn't anywhere else.
        if (bookmark.isEdited && !bookmark.isDeleted) continue;
        gone.add(bookmark.id);
        books.add(isbn);
      }
    }
    if (books.isEmpty) return;
    _database.writeBookmarks(changed, gone: gone);
    books.forEach(open);
  }

  static StoredBookmark _imported(
    String isbn,
    Bookmark bookmark,
    _Places places,
  ) {
    final position = (
      track: bookmark.position.trackIndex,
      offset: bookmark.position.offset,
    );
    final (:time, :title) = places.find(position);
    return (
      id: bookmark.id,
      isbn: isbn,
      kind: BookmarkKind.libroFm,
      position: position,
      time: time,
      chapterTitle: title,
      note: bookmark.note ?? '',
      createdAt: bookmark.createdAt,
      changedAt: bookmark.changedAt,
      isEdited: false,
      isDeleted: false,
    );
  }

  /// The tracks of a book are known now, so its bookmarks can be played.
  void locate(String isbn) {
    final bookmarks = _database.readBookmarks(isbn);
    if (bookmarks.isEmpty) return;
    final places = _Places(_database, isbn);
    _database.writeBookmarks([
      for (final bookmark in bookmarks)
        switch (places.find(bookmark.position)) {
          (:final time, :final title) => (
            id: bookmark.id,
            isbn: isbn,
            kind: bookmark.kind,
            position: bookmark.position,
            time: time,
            chapterTitle: title,
            note: bookmark.note,
            createdAt: bookmark.createdAt,
            changedAt: bookmark.changedAt,
            isEdited: bookmark.isEdited,
            isDeleted: bookmark.isDeleted,
          ),
        },
    ]);
    open(isbn);
  }
}

/// Finds positions in the audio of a book. Reads its tracks only if there is one.
final class _Places {
  _Places(this._database, this._isbn);

  final AppDatabase _database;
  final String _isbn;
  late final _tracks = _database.readTracks(_isbn);
  late final _timeline = TrackTimeline.of(_tracks);

  ({Duration? time, String? title}) find(StoredPosition position) {
    final time = _timeline?.toTime(position);
    return (
      time: time,
      title: time == null ? null : _tracks[position.track].chapterTitle,
    );
  }
}
