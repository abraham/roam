// Checks how Libro.fm saves listening positions, on one book of a real account:
//
//     dart run tool/check_positions.dart "Title"
//
// Asks before it changes anything. Afterwards it puts back the position and
// whether the book is finished, but not when it was last played.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:librofm/librofm.dart';

import 'src/account.dart';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    stderr.writeln('Usage: dart run tool/check_positions.dart "Title"');
    exitCode = 64;
    return;
  }
  await withAccount((account) => checkPositions(account, arguments.single));
}

Future<void> checkPositions(
  Account account,
  String title, {
  Duration interval = const Duration(seconds: 5),
  Duration limit = const Duration(minutes: 1),
}) async {
  final Account(:client, :recorder) = account;
  final book = _find(await client.library(), title);
  final before = book?.state;
  final isHidden = before?.isHidden;
  if (book == null || before == null || isHidden == null) {
    if (book != null) print('Not testing: its state is not known.');
    exitCode = 1;
    return;
  }

  /// As Libro.fm last sent them.
  String bookmarks() => switch (recorder.books.lastWhere(
    (b) => '${b['isbn']}' == book.isbn,
  )) {
    {'user_metadata': {'bookmarks': final Object? value}} => jsonEncode(value),
    _ => 'missing',
  };
  final bookmarksBefore = bookmarks();
  final isFinished = before.isFinished;

  final original =
      before.position ??
      const ListeningPosition(trackIndex: 0, offset: Duration.zero);
  final track = original.trackIndex == 0 ? 1 : 0;

  print('\n${book.title}, ${book.isbn}');
  print('Now: ${_describe(before)}');
  if (before.position == null) {
    print('It was never played. Afterwards it will be at the start instead.');
  }
  print('Close Libro.fm on your other devices, so they do not interfere.');
  stdout.write('Type "yes" to change it and put it back: ');
  if (stdin.readLineSync()?.trim() != 'yes') {
    print('Nothing was changed.');
    return;
  }

  Future<Object?> save(
    ListeningPosition position, {
    bool? finished,
    Duration touchedAgo = Duration.zero,
    Duration changedAgo = Duration.zero,
    CancelToken? cancelToken,
  }) {
    final now = DateTime.fromMillisecondsSinceEpoch(
      DateTime.now().millisecondsSinceEpoch,
      isUtc: true,
    );
    return account.sync({
      'isbn': int.tryParse(book.isbn) ?? book.isbn,
      'hide': isHidden,
      // Has to be a string: Libro.fm takes the boolean true for false.
      'finished': finished?.toString(),
      'track_index': position.trackIndex,
      'track_seconds': position.offset.inMilliseconds / 1000,
      'last_touched_at': now.subtract(touchedAgo).toIso8601String(),
      'changed_at': now.subtract(changedAgo).toIso8601String(),
    }, cancelToken);
  }

  Future<BookState?> read([CancelToken? cancelToken]) async =>
      (await client.library(cancelToken: cancelToken))
          .where((b) => b.isbn == book.isbn)
          .firstOrNull
          ?.state;

  // Ctrl-C stops the test, but not putting everything back.
  final cancelToken = CancelToken();
  final interrupts = ProcessSignal.sigint.watch().listen((_) {
    print('\nStopping, and putting everything back.');
    if (!cancelToken.isCancelled) cancelToken.cancel();
  });

  var seconds = 0;
  var latest = before;
  var lastSent = isFinished;

  /// Saves another position each time, to see whether it was accepted.
  Future<void> test(
    String name, {
    bool? finished,
    Duration touchedAgo = Duration.zero,
    Duration changedAgo = Duration.zero,
  }) async {
    if (cancelToken.isCancelled) return;
    final position = ListeningPosition(
      trackIndex: track,
      offset: Duration(seconds: seconds += 5),
    );
    await check(name, () async {
      lastSent = finished ?? lastSent;
      final updated = await save(
        position,
        finished: finished,
        touchedAgo: touchedAgo,
        changedAgo: changedAgo,
        cancelToken: cancelToken,
      );
      await _wait(interval * 2, cancelToken);
      final state = await read(cancelToken);
      latest = state ?? latest;
      return '${_isAt(state, position) ? 'accepted' : 'IGNORED'}, '
          'updated $updated\n  ${_describe(state)}\n  bookmarks '
          '${bookmarks() == bookmarksBefore ? 'unchanged' : 'CHANGED'}';
    });
  }

  const hour = Duration(hours: 1);
  try {
    await test('finished null');
    await test('finished "${!isFinished}"', finished: !isFinished);
    await test('finished "$isFinished"', finished: isFinished);
    await test('older changed_at', changedAgo: hour);
    await test('older last_touched_at', touchedAgo: hour);
  } finally {
    var isRestored = false;
    await check('put back', () async {
      final watch = Stopwatch()..start();
      // Leave it alone when it is right already. What was sent last may not have
      // been read yet.
      final isChanged =
          latest.isFinished != isFinished || lastSent != isFinished;
      await save(original, finished: isChanged ? isFinished : null);
      // Until then, the library may still have what was there before the test.
      await _wait(interval * 3, null);
      while (true) {
        final state = await read();
        isRestored = _isAt(state, original) && state?.isFinished == isFinished;
        if (isRestored || watch.elapsed >= limit) {
          return '${isRestored ? 'ok' : 'FAILED'}\n  ${_describe(state)}';
        }
        await _wait(interval, null);
      }
    });
    if (!isRestored) {
      print('PUT IT BACK YOURSELF:\n  ${_describe(before)}');
      exitCode = 1;
    }
    if (bookmarks() != bookmarksBefore) {
      print('BOOKMARKS CHANGED. They were: $bookmarksBefore');
      exitCode = 1;
    }
    await interrupts.cancel();
  }
}

Book? _find(List<Book> books, String title) {
  final wanted = title.toLowerCase();
  final similar = [
    ...books.where((b) => b.title.toLowerCase().contains(wanted)),
  ];
  final exact = [...similar.where((b) => b.title.toLowerCase() == wanted)];
  final found = exact.isEmpty ? similar : exact;
  if (found.length == 1) return found.single;
  print('Found ${found.length} books: ${found.map((b) => b.title).join(', ')}');
  return null;
}

/// Libro.fm may round the seconds.
bool _isAt(BookState? state, ListeningPosition position) {
  final actual = state?.position;
  return actual != null &&
      actual.trackIndex == position.trackIndex &&
      (actual.offset - position.offset).abs() < const Duration(seconds: 1);
}

String _describe(BookState? state) =>
    'track_index ${state?.position?.trackIndex}, '
    'offset ${state?.position?.offset}, finished ${state?.isFinished}, '
    'hidden ${state?.isHidden}, listened ${state?.listenedAt}, '
    'changed ${state?.changedAt}';

Future<void> _wait(Duration duration, CancelToken? cancelToken) => Future.any([
  Future<void>.delayed(duration),
  if (cancelToken != null) cancelToken.whenCancel,
]);
