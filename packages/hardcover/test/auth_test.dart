import 'dart:convert';

import 'package:clock/clock.dart';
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
      config: config,
    );
  });

  Uri redirect(Map<String, String> answer) =>
      Uri.parse('dev.abraham.roam:/hardcover').replace(queryParameters: answer);

  final signIn = HardcoverSignIn(
    url: Uri.parse('https://hardcover.app/oauth2/authorize?state=s'),
    state: 's',
    codeVerifier: 'v',
  );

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

  test('goes on with a sign-in that was saved', () {
    final started = auth.start();
    final saved = jsonEncode(started);
    final restored = HardcoverSignIn.fromJson(
      jsonDecode(saved) as Map<String, Object?>,
    );
    expect(restored, started);
    for (final other in [
      <String, Object?>{},
      {...started.toJson(), 'state': null},
    ]) {
      expect(() => HardcoverSignIn.fromJson(other), throwsFormatException);
    }
  });

  test('has tokens that can be saved', () {
    final tokens = HardcoverTokens(
      accessToken: 'hc_at_1',
      refreshToken: 'hc_rt_1',
      expiresAt: DateTime.utc(2027, 1, 7, 12, 30),
    );
    final json = jsonDecode(jsonEncode(tokens)) as Map<String, Object?>;
    expect(HardcoverTokens.fromJson(json), tokens);
    for (final other in [
      <String, Object?>{},
      {...json, 'expires_at': 'soon'},
    ]) {
      expect(() => HardcoverTokens.fromJson(other), throwsFormatException);
    }
  });

  test('prints no secrets', () {
    final started = auth.start();
    expect('$started', isNot(contains(started.state)));
    expect('$started', isNot(contains(started.codeVerifier)));
    final tokens = HardcoverTokens(
      accessToken: 'hc_at_1',
      refreshToken: 'hc_rt_1',
      expiresAt: DateTime.utc(2027),
    );
    expect('$tokens', isNot(contains('hc_')));
  });

  test('exchanges the code for tokens', () async {
    hardcover.answer(tokens);
    final now = DateTime.utc(2026, 12, 31);
    final result = await withClock(
      Clock.fixed(now),
      () => auth.finish(
        redirect({'code': 'abc', 'state': 's', 'iss': issuer}),
        signIn,
      ),
    );
    expect(result.accessToken, 'hc_at_1');
    expect(result.refreshToken, 'hc_rt_1');
    expect(result.expiresAt, now.add(const Duration(days: 7)));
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

  test('knows Hardcover by its own name, also with a proxy', () async {
    final proxied = HardcoverAuth(
      hardcover.dio,
      clientId: 'client',
      redirectUri: Uri.parse('dev.abraham.roam:/hardcover'),
      config: const HardcoverConfig(
        userAgent: 'test',
        apiUrl: 'https://proxy.test/hardcover',
      ),
    );
    Future<HardcoverTokens> finish(String issuer) => proxied.finish(
      redirect({'code': 'abc', 'state': 's', 'iss': issuer}),
      signIn,
    );
    await expectLater(
      finish('https://proxy.test/hardcover'),
      throwsA(isA<HardcoverRedirectException>()),
    );
    hardcover.answer(tokens);
    expect((await finish(issuer)).accessToken, 'hc_at_1');
    expect(
      '${hardcover.requests.single.uri}',
      'https://proxy.test/hardcover/oauth2/token',
    );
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
        auth.finish(redirect(answer), signIn),
        throwsA(isA<HardcoverRedirectException>()),
      );
      expect(hardcover.requests, isEmpty);
    });
  }

  test('says when the person said no', () {
    expect(
      auth.finish(
        redirect({'error': 'access_denied', 'state': 's', 'iss': issuer}),
        signIn,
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
        signIn,
      ),
      throwsA(
        isA<HardcoverSignInException>().having(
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
