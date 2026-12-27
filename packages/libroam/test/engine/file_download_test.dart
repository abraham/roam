import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/engine/downloads/file_download.dart';

/// Uses a real server and real connections.
void main() {
  late HttpServer server;
  late Directory folder;
  late File file;
  late Dio dio;
  late List<HttpHeaders> requests;
  late int port;

  /// What the server has now.
  late List<int> content;
  late String etag;

  setUp(() async {
    folder = Directory.systemTemp.createTempSync();
    file = File('${folder.path}/file');
    content = List.generate(300000, (i) => i % 251);
    etag = '"1"';
    requests = [];
    dio = Dio();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    port = server.port;
    server.listen((request) async {
      requests.add(request.headers);
      final response = request.response..headers.set('etag', etag);
      final range = request.headers.value('range');
      if (request.uri.path == '/broken') {
        response.contentLength = content.length;
        final socket = await response.detachSocket();
        socket.add(content.sublist(0, 1000));
        await socket.flush();
        return socket.destroy();
      }
      if (request.uri.path == '/expired') {
        response.statusCode = 403;
      } else if (range != null && request.headers.value('if-range') == etag) {
        final from = int.parse(range.split('=').last.split('-').first);
        if (from >= content.length) {
          response.statusCode = 416;
        } else {
          response
            ..statusCode = 206
            ..headers.set(
              'content-range',
              'bytes $from-${content.length - 1}/${content.length}',
            )
            ..add(content.sublist(from));
        }
      } else {
        response
          ..contentLength = content.length
          ..add(content);
      }
      await response.close();
    });
  });
  tearDown(() async {
    dio.close(force: true);
    await server.close(force: true);
    folder.deleteSync(recursive: true);
  });

  String? saved;
  Future<void> run({
    String path = '/',
    String? validator,
    int space = 1000000,
  }) {
    saved = validator;
    return FileDownload(
      dio,
      file: file,
      validator: validator,
      onValidator: (validator) => saved = validator,
      onProgress: (_, _) {},
      hasSpaceFor: (bytes) async => bytes <= space,
    ).run(Uri.parse('http://localhost:$port$path'), CancelToken());
  }

  test('continues with what is missing', () async {
    file.writeAsBytesSync(content.sublist(0, 100000));
    await run(validator: etag);
    expect(requests.single.value('range'), 'bytes=100000-');
    expect(file.readAsBytesSync(), content);
  });

  test('starts over when the file changed', () async {
    file.writeAsBytesSync(content.sublist(0, 100000));
    content = List.filled(200000, 7);
    etag = '"2"';
    await run(validator: '"1"');
    expect(file.readAsBytesSync(), content);
    expect(saved, '"2"');
  });

  test('starts over when it cannot know whether the file changed', () async {
    file.writeAsBytesSync([1, 2, 3]);
    await run();
    expect(requests.single.value('range'), isNull);
    expect(file.readAsBytesSync(), content);
  });

  test('starts over when there is nothing after what it has', () async {
    file.writeAsBytesSync(List.filled(content.length, 1));
    await run(validator: etag);
    expect(requests, hasLength(2));
    expect(file.readAsBytesSync(), content);
  });

  test('notices when the connection ends early', () async {
    await expectLater(run(path: '/broken'), throwsA(isA<ConnectionLost>()));
  });

  test('keeps what it has when the link is too old', () async {
    file.writeAsBytesSync([1, 2, 3]);
    await expectLater(
      run(path: '/expired', validator: etag),
      throwsA(isA<LinkRefused>()),
    );
    expect(file.readAsBytesSync(), [1, 2, 3]);
  });

  test('only needs space for what is missing', () async {
    file.writeAsBytesSync(content.sublist(0, 100000));
    await expectLater(
      run(validator: etag, space: 199999),
      throwsA(isA<NotEnoughSpace>()),
    );
    expect(file.lengthSync(), 100000);
    await run(validator: etag, space: 200000);
    expect(file.readAsBytesSync(), content);
  });

  test('notices when there is no connection', () async {
    await server.close(force: true);
    await expectLater(run(), throwsA(isA<ConnectionLost>()));
  });
}
