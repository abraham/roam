import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:librofm/librofm.dart';

const config = LibroFmConfig(userAgent: 'test');

/// Answers requests in the order the answers were added, and records them.
class FakeLibroFm implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  final _answers = <ResponseBody Function()>[];

  /// Called when a request arrives, before it is answered.
  void Function()? onRequest;

  Dio get dio => Dio()..httpClientAdapter = this;

  void answer(
    Object? json, {
    int status = 200,
    Map<String, String> headers = const {},
  }) => answerText(jsonEncode(json), status: status, headers: headers);

  /// A header with several lines is sent once for each of them.
  void answerText(
    String body, {
    int status = 200,
    Map<String, String> headers = const {},
  }) => _answers.add(
    () => ResponseBody.fromString(
      body,
      status,
      headers: {
        for (final MapEntry(:key, :value) in headers.entries)
          key: value.split('\n'),
      },
    ),
  );

  void fail(Object error) => _answers.add(() => throw error);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    onRequest?.call();
    return _answers.removeAt(0)();
  }

  @override
  void close({bool force = false}) {}
}
