@TestOn('browser')
library;

import 'package:async/async.dart';
import 'package:librofm/librofm.dart';
import 'package:test/test.dart';

void main() {
  test('works in a browser through a proxy', () async {
    final proxy = StreamQueue(spawnHybridUri('proxy.dart').stream);
    final config = LibroFmConfig(
      userAgent: 'test',
      baseUrl: 'http://localhost:${await proxy.next}/libro',
    );

    final client = LibroFmClient(Dio(), accessToken: 'token', config: config);
    expect(await client.accountId(), '5');
    expect(await proxy.next, {
      'request': 'GET /libro/oauth/token/info',
      'authorization': 'Bearer token',
      'version': config.appVersion,
      'body': '',
    });

    // The browser doesn't say which server answered.
    await expectLater(
      LibroFmAuth(Dio(), config: config).signIn(email: 'a', password: 'b'),
      throwsA(isA<LibroFmBlockedException>()),
    );
    await proxy.cancel();
  });
}
