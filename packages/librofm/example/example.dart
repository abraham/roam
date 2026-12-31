// Signs in, lists the books in progress, and signs out again:
//
//     dart run example/example.dart
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:librofm/librofm.dart';

Future<void> main() async {
  const config = LibroFmConfig(userAgent: 'my_app (+https://example.com)');
  final dio = Dio();
  final auth = LibroFmAuth(dio, config: config);
  try {
    final token = await auth.signIn(
      email: _ask('Libro.fm email: '),
      password: _ask('Password: ', isSecret: true),
    );
    try {
      final client = LibroFmClient(dio, accessToken: token, config: config);
      for (final Book(:title, :state) in await client.library()) {
        if (state case BookState(:final position?, isFinished: false)) {
          print('$title: track ${position.trackIndex + 1}, ${position.offset}');
        }
      }
    } finally {
      // It has no expiry date.
      await auth.revoke(token);
    }
  } on LibroFmException catch (e) {
    print(e);
    exitCode = 1;
  } finally {
    dio.close();
  }
}

String _ask(String question, {bool isSecret = false}) {
  stdout.write(question);
  if (!isSecret || !stdin.hasTerminal) return stdin.readLineSync() ?? '';
  stdin.echoMode = false;
  try {
    return stdin.readLineSync() ?? '';
  } finally {
    stdin.echoMode = true;
    stdout.writeln();
  }
}
