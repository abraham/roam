import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

/// Saves each answer of Libro.fm as a file, without tokens and signatures.
class Recorder extends Interceptor {
  Recorder(this.directory);

  factory Recorder.inRepository() => Recorder(
    Directory.fromUri(
      Platform.script.resolve('../../../tmp/librofm/${_now()}/'),
    ),
  );

  /// Where they can stay, unlike in the repository.
  factory Recorder.inHome() {
    final home = Platform.environment['HOME'];
    if (home == null) throw StateError('HOME is not set');
    return Recorder(Directory('$home/librofm-answers/${_now()}'));
  }

  static String _now() =>
      DateTime.now().toIso8601String().split('.').first.replaceAll(':', '-');

  final Directory directory;

  /// The books in the answers so far, as Libro.fm sent them.
  final books = <Map<String, Object?>>[];
  var _count = 0;

  @override
  void onResponse(
    Response<Object?> response,
    ResponseInterceptorHandler handler,
  ) {
    final request = response.requestOptions;
    final number = '${++_count}'.padLeft(3, '0');
    final path = request.uri.path.replaceAll(RegExp('[^a-zA-Z0-9]+'), '-');
    final page = request.queryParameters['page'];
    final format = request.queryParameters['format'];
    final name = [
      '$number-${request.method}$path',
      if (page != null) 'page-$page',
      ?format,
    ].join('-');

    directory.createSync(recursive: true);
    // Requests to /oauth have the password or token.
    if (request.data != null && !request.uri.path.startsWith('/oauth/')) {
      _save('$name-request.json', request.data);
    }
    final text = '${response.data}';
    try {
      final json = jsonDecode(text);
      if (json case {'audiobooks': final List<Object?> values}) {
        books.addAll(values.whereType());
      }
      _save('$name-${response.statusCode}.json', json);
    } on FormatException {
      File.fromUri(
        directory.uri.resolve('$name-${response.statusCode}.txt'),
      ).writeAsStringSync(text);
    }
    handler.next(response);
  }

  void _save(String name, Object? json) =>
      File.fromUri(directory.uri.resolve(name)).writeAsStringSync(
        '${const JsonEncoder.withIndent('  ').convert(redact(json))}\n',
      );

  static Object? redact(Object? json) => switch (json) {
    final Map<String, Object?> map => {
      for (final MapEntry(:key, :value) in map.entries)
        key: key.endsWith('token') && value is String
            ? 'REDACTED'
            : redact(value),
    },
    final List<Object?> list => [...list.map(redact)],
    final String text when RegExp(r'^https?://\S+\?\S+$').hasMatch(text) =>
      '${text.split('?').first}?REDACTED',
    _ => json,
  };
}
