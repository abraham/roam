import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:hardcover/hardcover.dart';

const config = HardcoverConfig(userAgent: 'test');

/// Answers requests in the order the answers were added, and records them.
class FakeHardcover implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  final _answers = <ResponseBody Function()>[];

  Dio get dio => Dio()..httpClientAdapter = this;

  /// The variables of each query.
  List<Object?> get variables => [
    for (final request in requests)
      (request.data as Map<String, Object?>)['variables'],
  ];

  void data(Map<String, Object?> data) => answer({'data': data});

  void answer(
    Object? json, {
    int status = 200,
    Map<String, String> headers = const {},
  }) => answerText(jsonEncode(json), status: status, headers: headers);

  void answerText(
    String body, {
    int status = 200,
    Map<String, String> headers = const {},
  }) => _answers.add(
    () => ResponseBody.fromString(
      body,
      status,
      headers: {
        for (final MapEntry(:key, :value) in headers.entries) key: [value],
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
    return _answers.removeAt(0)();
  }

  @override
  void close({bool force = false}) {}
}
