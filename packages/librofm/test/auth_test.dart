import 'package:dio/dio.dart';
import 'package:librofm/librofm.dart';
import 'package:test/test.dart';

import 'fake_libro_fm.dart';

void main() {
  late FakeLibroFm libroFm;
  late LibroFmAuth auth;

  setUp(() {
    libroFm = FakeLibroFm();
    auth = LibroFmAuth(libroFm.dio, config: config);
  });

  Future<String> signIn() => auth.signIn(email: 'a@b.test', password: 'secret');

  test('signs in as itself, with a compatible version', () async {
    libroFm.answer({'access_token': 'token', 'token_type': 'bearer'});

    expect(await signIn(), 'token');

    final request = libroFm.requests.single;
    expect(request.method, 'POST');
    expect('${request.uri}', 'https://libro.fm/oauth/token');
    expect(request.data, {
      'grant_type': 'password',
      'username': 'a@b.test',
      'password': 'secret',
    });
    expect(request.headers['User-Agent'], 'test');
    expect(request.headers['X-LibroFm-AppVer'], isNotEmpty);
    expect(request.headers, isNot(contains('Authorization')));
  });

  for (final (name, status, headers, body) in [
    (
      'a header',
      401,
      {'www-authenticate': 'Bearer realm="Doorkeeper", error="invalid_grant"'},
      {'status': 'unauthorized'},
    ),
    ('the body', 400, <String, String>{}, {'error': 'invalid_grant'}),
    ('nothing else', 401, <String, String>{}, {'status': 'unauthorized'}),
  ]) {
    test('recognizes wrong credentials by $name', () {
      libroFm.answer(body, status: status, headers: headers);
      expect(signIn(), throwsA(isA<LibroFmInvalidCredentialsException>()));
    });
  }

  test('does not blame the credentials for a problem with the client', () {
    libroFm.answer(
      {'status': 'unauthorized'},
      status: 401,
      headers: {'www-authenticate': 'Bearer error="unsupported_grant_type"'},
    );
    expect(
      signIn(),
      throwsA(
        isA<LibroFmServerException>().having(
          (e) => e.error,
          'error',
          'unsupported_grant_type',
        ),
      ),
    );
  });

  for (final (name, headers) in [
    ('', {'server': 'awselb/2.0'}),
    (', and a proxy hides that', {'server': 'proxy'}),
    (', and a browser hides that', <String, String>{}),
  ]) {
    test('does not blame the credentials when the client is blocked$name', () {
      libroFm.answerText('', status: 401, headers: headers);
      expect(signIn(), throwsA(isA<LibroFmBlockedException>()));
    });
  }

  test('keeps the password out of errors', () async {
    libroFm.fail(
      DioException.connectionTimeout(
        timeout: Duration.zero,
        requestOptions: RequestOptions(data: 'secret'),
      ),
    );
    await expectLater(
      signIn(),
      throwsA(
        isA<LibroFmNetworkException>()
            .having((e) => e.reason, 'reason', 'connectionTimeout')
            .having((e) => e.cause, 'cause', isNot(isA<DioException>())),
      ),
    );
  });

  test('revokes a token', () async {
    libroFm.answer(<String, Object?>{});

    await auth.revoke('token');

    expect(libroFm.requests.single.uri.path, '/oauth/revoke');
    expect(libroFm.requests.single.data, {'token': 'token'});
  });
}
