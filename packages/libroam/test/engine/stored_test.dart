import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/engine/database/database.dart';

void main() {
  DateTime day(int day) => DateTime.utc(2026, 1, day);

  test('a copy of progress loses nothing, and can clear something', () {
    // Nothing is what it would be by default.
    final progress = StoredProgress(
      position: (track: 2, offset: const Duration(seconds: 3)),
      time: const Duration(minutes: 4),
      duration: const Duration(hours: 5),
      listenedAt: day(6),
      changedAt: day(7),
      isFinished: true,
      isSynced: true,
      isBeforeSync: true,
      movedAt: day(8),
      isFinishNew: true,
      wantsHidden: false,
    );
    List<Object?> valuesOf(StoredProgress progress) => [
      progress.position,
      progress.time,
      progress.duration,
      progress.listenedAt,
      progress.changedAt,
      progress.isFinished,
      progress.isSynced,
      progress.isBeforeSync,
      progress.movedAt,
      progress.isFinishNew,
      progress.wantsHidden,
    ];
    expect(valuesOf(progress.copyWith()), valuesOf(progress));

    final cleared = progress.copyWith(
      time: () => null,
      duration: () => null,
      movedAt: () => null,
      wantsHidden: () => null,
    );
    expect(cleared.time, isNull);
    expect(cleared.duration, isNull);
    expect(cleared.movedAt, isNull);
    expect(cleared.wantsHidden, isNull);
  });

  test('a copy of a bookmark loses nothing, and can clear its place', () {
    final bookmark = StoredBookmark(
      id: 'a',
      isbn: '1',
      kind: BookmarkKind.libroFm,
      position: (track: 2, offset: const Duration(seconds: 3)),
      time: const Duration(minutes: 4),
      chapterTitle: 'Prologue',
      note: 'Good',
      createdAt: day(5),
      changedAt: day(6),
      isEdited: true,
      isDeleted: true,
    );
    List<Object?> valuesOf(StoredBookmark bookmark) => [
      bookmark.id,
      bookmark.isbn,
      bookmark.kind,
      bookmark.position,
      bookmark.time,
      bookmark.chapterTitle,
      bookmark.note,
      bookmark.createdAt,
      bookmark.changedAt,
      bookmark.isEdited,
      bookmark.isDeleted,
    ];
    expect(valuesOf(bookmark.copyWith()), valuesOf(bookmark));

    final cleared = bookmark.copyWith(
      time: () => null,
      chapterTitle: () => null,
    );
    expect(cleared.time, isNull);
    expect(cleared.chapterTitle, isNull);
  });
}
