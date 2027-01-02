// Checks the client against a real account, without changing anything in it:
//
//     dart run tool/check_account.dart
//
// Prints no titles, links, or credentials. The saved answers do have titles.
import 'package:librofm/librofm.dart';

import 'src/account.dart';

Future<void> main() => withAccount(checkAccount);

Future<void> checkAccount(Account account) async {
  final Account(:client, :recorder) = account;
  await check('accountId', () async {
    await client.accountId();
    return 'ok';
  });
  await check('wishlist', () async {
    final books = await client.wishlist();
    int count(bool Function(Book) test) => books.where(test).length;
    return '${books.length} books, '
        '${count((b) => b.title.isNotEmpty)} with a title, '
        '${count((b) => b.authors.isNotEmpty)} with authors, '
        '${count((b) => b.coverUrl != null)} with a cover, '
        '${count((b) => b.duration != null)} with a duration, '
        '${count((b) => b.state != null)} with a state';
  });
  var books = <Book>[];
  await check('library', () async {
    books = await client.library();
    int count(bool Function(Book) test) => books.where(test).length;
    return '${books.length} books, '
        '${count((b) => b.series != null)} with a series, '
        '${count((b) => b.seriesNumber != null)} with a series number, '
        '${count((b) => b.state != null)} with a state, '
        '${count((b) => b.state?.position != null)} with a position, '
        '${count((b) => b.state?.isArchived != null)} hidden or not, '
        '${count((b) => b.state?.isArchived ?? false)} hidden, '
        '${count((b) => b.state?.isFinished ?? false)} finished';
  });
  if (books.isEmpty) return;

  final numbers = <String, int>{};
  for (final book in recorder.books) {
    final number = book['series_num'];
    if (book['series'] == null || num.tryParse('$number') != null) continue;
    final format = book.containsKey('series_num') ? '"$number"' : 'missing';
    numbers[format] = (numbers[format] ?? 0) + 1;
  }
  print('series without a readable number: $numbers');

  // If tracks count from zero, some may be 0 and none can be the track count.
  final indexes = [
    for (final book in books)
      if ((book.state?.position, book.trackCount) case (
        final position?,
        final trackCount?,
      ))
        (position.trackIndex, trackCount),
  ];
  print(
    'track_index: ${indexes.where((i) => i.$1 == 0).length} at 0, '
    '${indexes.where((i) => i.$1 == i.$2 - 1).length} at track_count - 1, '
    '${indexes.where((i) => i.$1 == i.$2).length} at track_count, '
    '${indexes.where((i) => i.$1 > i.$2).length} beyond it',
  );

  final book = books.first;
  await check('mp3Manifest', () async {
    final manifest = await client.mp3Manifest(book.isbn);
    if (manifest == null) return 'none';
    final expiry = manifest.expiresAt?.difference(DateTime.now());
    return '${manifest.parts.length} parts, '
        '${manifest.tracks.length} tracks '
        '(library says ${book.trackCount}), '
        'numbered from ${manifest.tracks.firstOrNull?.number}, '
        'expires in ${expiry?.inMinutes} minutes';
  });
  await check('bookState', () async {
    final state = await client.bookState(book.isbn);
    return state == book.state ? 'same as in the library' : 'DIFFERENT';
  });
  await check('m4bManifest', () async {
    final manifest = await client.m4bManifest(book.isbn);
    return manifest == null
        ? 'none, see the last download-manifest'
        : '${manifest.parts.single.sizeInBytes} bytes';
  });
}
