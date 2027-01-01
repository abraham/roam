// Checks the client against the real catalog, without changing anything:
//
//     dart run tool/check_catalog.dart 9780593135204
//
// Give it the ISBN-13 of a book in a series. It asks for a token of your own, from
// https://hardcover.app/account/api/keys/new with only the scope `read:catalog`. It is
// not saved.
import 'dart:io';

import 'package:hardcover/hardcover.dart';

Future<void> main(List<String> arguments) async {
  if (arguments.isEmpty || !stdin.hasTerminal) {
    stderr.writeln('Run this in a terminal, with the ISBN-13 of a book.');
    exitCode = 64;
    return;
  }
  stdout.write('Hardcover token: ');
  stdin.echoMode = false;
  final String token;
  try {
    token = (stdin.readLineSync() ?? '').trim().replaceFirst('Bearer ', '');
  } finally {
    stdin.echoMode = true;
    stdout.writeln();
  }

  final dio = Dio();
  try {
    final client = HardcoverClient(
      dio,
      accessToken: token,
      config: const HardcoverConfig(
        userAgent: 'hardcover-check (+https://github.com/abraham/roam)',
      ),
    );
    await _check(client, arguments);
  } on HardcoverException catch (e) {
    stderr.writeln('FAILED: $e');
    exitCode = 1;
  } finally {
    dio.close();
  }
}

Future<void> _check(HardcoverClient client, List<String> isbns) async {
  final books = await client.booksByIsbn(isbns);
  print('booksByIsbn: ${books.length} of ${isbns.length}');
  if (books.isEmpty) return;
  final book = books.values.first;
  print('  ${_describe(book)}, audiobooks ${book.audioIsbns}');

  final author = book.authors.firstOrNull;
  final found = await client.search('${book.title} ${author?.name ?? ''}');
  final place = found.indexWhere((other) => other.id == book.id);
  print('search: ${found.length} books, this one is at $place');

  if (book.series.firstOrNull case final place?) {
    final series = await client.series(place.seriesId);
    print(
      'series: ${series?.name}, ${series?.mainBookCount} main books, '
      '${series?.books.length} in all',
    );
    for (final SeriesEntry(:position, :book) in series?.books ?? const []) {
      print('  ${position ?? '-'}: ${_describe(book)}');
    }
    for (final SeriesEntry(:label, :book) in series?.compilations ?? const []) {
      print('  compilation $label: ${_describe(book)}');
    }
  }

  if (author != null) {
    final books = await client.authorBooks(author.id);
    print('authorBooks: ${books?.length} by ${author.name}');
    books?.take(5).forEach((book) => print('  ${_describe(book)}'));
  }
}

String _describe(HardcoverBook book) =>
    '${book.title} (${book.kind.name}, ${book.releaseYear}, '
    '${book.readerCount} readers)';
