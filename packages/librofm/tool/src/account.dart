import 'dart:io';

import 'package:librofm/librofm.dart';
import 'package:librofm/src/api.dart';

import 'recorder.dart';

/// A signed-in account.
class Account {
  Account(this.client, this.recorder, this._api, this._token);

  final LibroFmClient client;
  final Recorder recorder;
  final Api _api;
  final String _token;

  /// The answer as it is, for what [client] doesn't read.
  Future<Map<String, Object?>> get(
    String path, [
    Map<String, Object?> query = const {},
  ]) => _api.send('GET', path, query: query, accessToken: _token);

  /// Sends [audiobook] as it is, for values that [client] doesn't support.
  Future<Object?> sync(
    Map<String, Object?> audiobook, [
    CancelToken? cancelToken,
  ]) async {
    final json = await _api.send(
      'POST',
      '/api/v12/library/sync_library',
      body: {
        'audiobooks': [audiobook],
      },
      accessToken: _token,
      cancelToken: cancelToken,
    );
    return json['updated_isbns'];
  }
}

/// Asks for credentials, signs in, runs [body], and signs out again.
///
/// Saves the answers with [recorder], or else in the `tmp` folder of the repository, which
/// git ignores.
Future<void> withAccount(
  Future<void> Function(Account account) body, {
  Recorder? recorder,
  LibroFmConfig config = const LibroFmConfig(
    userAgent: 'librofm-check (+https://github.com/abraham/roam)',
  ),
}) async {
  if (!stdin.hasTerminal) {
    stderr.writeln('Run this in a terminal, to type the password unseen.');
    exitCode = 64;
    return;
  }
  stdout.write('Libro.fm email: ');
  final email = stdin.readLineSync() ?? '';
  stdout.write('Password: ');
  stdin.echoMode = false;
  final String password;
  try {
    password = stdin.readLineSync() ?? '';
  } finally {
    stdin.echoMode = true;
    stdout.writeln();
  }

  recorder ??= Recorder.inRepository();
  final dio = Dio()..interceptors.add(recorder);
  final auth = LibroFmAuth(dio, config: config);
  try {
    final token = await auth.signIn(email: email, password: password);
    print('signIn: ok');
    final client = LibroFmClient(dio, accessToken: token, config: config);
    try {
      await body(Account(client, recorder, Api(dio, config), token));
    } finally {
      await check('revoke', () async {
        await auth.revoke(token);
        try {
          await client.accountId();
        } on LibroFmUnauthorizedException {
          return 'ok';
        }
        exitCode = 1;
        return 'the token STILL WORKS';
      });
    }
  } on LibroFmException catch (e) {
    print(e);
    exitCode = 1;
  } finally {
    dio.close(force: true);
    print('Answers: ${recorder.directory.path}');
  }
}

/// Prints the result of [run], or why it failed.
Future<void> check(String name, Future<String> Function() run) async {
  try {
    print('$name: ${await run()}');
  } on LibroFmException catch (e) {
    print('$name: FAILED, $e');
    exitCode = 1;
  }
}
