import 'package:hardcover/hardcover.dart';
import 'package:hardcover/src/auth.dart' show codeChallenge;
import 'package:test/test.dart';

import 'fake_hardcover.dart';

void main() {
  late FakeHardcover hardcover;
  late HardcoverAuth auth;

  setUp(() {
    hardcover = FakeHardcover();
    auth = HardcoverAuth(
      hardcover.dio,
      clientId: 'client',
      redirectUri: Uri.parse('dev.abraham.roam:/hardcover'),
    );
  });

  Uri redirect(Map<String, String> answer) =>
      Uri.parse('dev.abraham.roam:/hardcover').replace(queryParameters: answer);

  const issuer = 'https://api.hardcover.app';
  const tokens = {
    'access_token': 'hc_at_1',
    'refresh_token': 'hc_rt_1',
    'expires_in': 604800,
  };

  test('makes the challenge of the example in RFC 7636', () {
    expect(
      codeChallenge('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'),
      'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
    );
  });

  test('asks only for the catalog, with new secrets each time', () {
    final first = auth.start();
    final query = first.url.queryParameters;
    expect(
      '${first.url}',
      startsWith('https://hardcover.app/oauth2/authorize'),
    );
    expect(query['scope'], 'read:catalog');
    expect(query['client_id'], 'client');
    expect(query['redirect_uri'], 'dev.abraham.roam:/hardcover');
    expect(query['state'], first.state);
    expect(query['code_challenge'], codeChallenge(first.codeVerifier));
    // The proof stays here.
    expect('${first.url}', isNot(contains(first.codeVerifier)));
    // At least what the RFC asks for.
    expect(first.codeVerifier.length, greaterThanOrEqualTo(43));

    final second = auth.start();
    expect(second.state, isNot(first.state));
    expect(second.codeVerifier, isNot(first.codeVerifier));
  });

  test('exchanges the code for tokens', () async {
    hardcover.answer(tokens);
    final result = await auth.finish(
      redirect({'code': 'abc', 'state': 's', 'iss': issuer}),
      state: 's',
      codeVerifier: 'v',
    );
    expect(result.accessToken, 'hc_at_1');
    expect(result.refreshToken, 'hc_rt_1');
    expect(result.expiresIn, const Duration(days: 7));
    final request = hardcover.requests.single;
    expect('${request.uri}', 'https://api.hardcover.app/oauth2/token');
    expect(request.contentType, 'application/x-www-form-urlencoded');
    expect(request.data, {
      'grant_type': 'authorization_code',
      'code': 'abc',
      'redirect_uri': 'dev.abraham.roam:/hardcover',
      'code_verifier': 'v',
      'client_id': 'client',
    });
  });

  for (final (name, answer) in [
    ('state', {'code': 'abc', 'state': 'other', 'iss': issuer}),
    ('issuer', {'code': 'abc', 'state': 's', 'iss': 'https://evil.test'}),
    ('missing issuer', {'code': 'abc', 'state': 's'}),
    ('missing code', {'state': 's', 'iss': issuer}),
    // Anything can open the redirect URI, also to say that it was denied.
    ('denial of another sign-in', {'error': 'access_denied', 'iss': issuer}),
  ]) {
    test('sends nothing for a wrong answer: $name', () async {
      await expectLater(
        auth.finish(redirect(answer), state: 's', codeVerifier: 'v'),
        throwsA(isA<HardcoverRedirectException>()),
      );
      expect(hardcover.requests, isEmpty);
    });
  }

  test('says when the person said no', () {
    expect(
      auth.finish(
        redirect({'error': 'access_denied', 'state': 's', 'iss': issuer}),
        state: 's',
        codeVerifier: 'v',
      ),
      throwsA(isA<HardcoverDeniedException>()),
    );
  });

  test(
    'refreshes, and says when the account has to be connected again',
    () async {
      hardcover
        ..answer(tokens)
        ..answer({'error': 'invalid_grant'}, status: 400)
        ..answer({'error': 'invalid_client'}, status: 401)
        ..answer({'error': 'Service temporarily unavailable'}, status: 503);
      expect((await auth.refresh('hc_rt_0')).refreshToken, 'hc_rt_1');
      expect(hardcover.requests.single.data, {
        'grant_type': 'refresh_token',
        'refresh_token': 'hc_rt_0',
        'client_id': 'client',
      });
      await expectLater(
        auth.refresh('hc_rt_0'),
        throwsA(isA<HardcoverUnauthorizedException>()),
      );
      // Those don't get better by connecting it again.
      for (final (status, error) in [(401, 'invalid_client'), (503, null)]) {
        await expectLater(
          auth.refresh('hc_rt_0'),
          throwsA(
            isA<HardcoverServerException>()
                .having((e) => e.statusCode, 'status', status)
                .having((e) => e.error, 'error', error),
          ),
        );
      }
    },
  );

  test('does not take a problem with the app for something else', () {
    expect(
      auth.finish(
        redirect({'error': 'invalid_scope', 'state': 's', 'iss': issuer}),
        state: 's',
        codeVerifier: 'v',
      ),
      throwsA(
        isA<HardcoverServerException>().having(
          (e) => e.error,
          'error',
          'invalid_scope',
        ),
      ),
    );
  });

  test('disconnects, although there is nothing in the answer', () async {
    hardcover.answerText('');
    await auth.revoke('hc_rt_1');
    expect('${hardcover.requests.single.uri}', endsWith('/oauth2/revoke'));
    expect(hardcover.requests.single.data, {
      'token': 'hc_rt_1',
      'client_id': 'client',
    });
  });
}
