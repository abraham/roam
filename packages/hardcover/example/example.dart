// Searches for books, and lists the series of the first one:
//
//     dart run example/example.dart The Hobbit
//
// It asks for an API key of your own, from https://hardcover.app/account/api/keys/new
// with only the scope `read:catalog`. It is not saved.
import 'dart:io';

import 'package:hardcover/hardcover.dart';

Future<void> main(List<String> arguments) async {
  if (arguments.isEmpty) {
    stderr.writeln('Usage: dart run example/example.dart <title>');
    exitCode = 64;
    return;
  }
  final dio = Dio();
  final client = HardcoverClient(
    dio,
    accessToken: _askForKey(),
    config: const HardcoverConfig(userAgent: 'my_app (+https://example.com)'),
  );
  try {
    final books = await client.search(arguments.join(' '));
    for (final HardcoverBook(:title, :authors, :releaseYear) in books) {
      final names = authors.map((author) => author.name).join(', ');
      print('$title by $names, $releaseYear');
    }

    final place = books.firstOrNull?.series.firstOrNull;
    if (place == null) return;
    final series = await client.series(place.seriesId);
    print('\n${place.name}:');
    for (final SeriesEntry(:label, :book) in series?.books ?? const []) {
      print('${label ?? '-'}: ${book.title}');
    }
  } on HardcoverException catch (e) {
    stderr.writeln(e);
    exitCode = 1;
  } finally {
    dio.close();
  }
}

String _askForKey() {
  stdout.write('Hardcover API key: ');
  final isHidden = stdin.hasTerminal;
  if (isHidden) stdin.echoMode = false;
  try {
    return (stdin.readLineSync() ?? '').trim().replaceFirst('Bearer ', '');
  } finally {
    if (isHidden) {
      stdin.echoMode = true;
      stdout.writeln();
    }
  }
}
