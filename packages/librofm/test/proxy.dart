import 'dart:convert';
import 'dart:io';

import 'package:stream_channel/stream_channel.dart';

/// Runs outside of the browser, as a proxy on another site that lets it send requests.
/// Sends its port, and then what it gets.
Future<void> hybridMain(StreamChannel<Object?> channel) async {
  final server = await HttpServer.bind('localhost', 0);
  channel.sink.add(server.port);
  await for (final request in server) {
    final response = request.response;
    response.headers
      ..set('Access-Control-Allow-Origin', '*')
      ..set(
        'Access-Control-Allow-Headers',
        'Authorization, Content-Type, X-LibroFm-AppVer',
      );
    if (request.method != 'OPTIONS') {
      channel.sink.add({
        'request': '${request.method} ${request.uri}',
        'authorization': request.headers.value('Authorization'),
        'version': request.headers.value('X-LibroFm-AppVer'),
        'body': await utf8.decodeStream(request),
      });
      if (request.uri.path.endsWith('/oauth/token')) {
        // As when Libro.fm blocks a client.
        response.statusCode = 401;
      } else {
        response.write('{"resource_owner_id": 5}');
      }
    }
    await response.close();
  }
}
