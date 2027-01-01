import 'dart:async';

import 'package:clock/clock.dart';
import 'package:hardcover/hardcover.dart';
import 'package:test/test.dart';

import 'fake_hardcover.dart';

void main() {
  late FakeHardcover hardcover;
  late List<HardcoverTokens> saved;

  final now = DateTime.utc(2026, 12, 31);
  setUp(() {
    hardcover = FakeHardcover();
    saved = [];
  });

  HardcoverClient connect({
    Duration left = const Duration(days: 7),
    FutureOr<void> Function(HardcoverTokens)? onTokens,
  }) => HardcoverClient.connected(
    hardcover.dio,
    auth: HardcoverAuth(
      hardcover.dio,
      clientId: 'client',
      redirectUri: Uri.parse('com.example.app:/hardcover'),
      config: config,
    ),
    tokens: HardcoverTokens(
      accessToken: 'access 0',
      refreshToken: 'refresh 0',
      expiresAt: now.add(left),
    ),
    onTokens: onTokens ?? saved.add,
    config: config,
  );

  void answerTokens(int number) => hardcover.answer({
    'access_token': 'access $number',
    'refresh_token': 'refresh $number',
    'expires_in': 604800,
  });
  void answerBooks() => hardcover.data({'books': <Object?>[]});

  /// The token of each query, and the refresh token of each refresh.
  List<Object?> sent() => [
    for (final request in hardcover.requests)
      request.headers['Authorization'] ??
          (request.data as Map<String, Object?>)['refresh_token'],
  ];

  void testNow(String name, Future<void> Function() body) =>
      test(name, () => withClock(Clock.fixed(now), body));

  testNow('uses the access token while it works', () async {
    answerBooks();
    await connect().booksById([1]);
    expect(sent(), ['Bearer access 0']);
    expect(saved, isEmpty);
  });

  for (final (name, left) in [
    ('has ended', const Duration(days: -1)),
    ('is about to end', const Duration(minutes: 1)),
  ]) {
    testNow('replaces an access token that $name, and saves the new one '
        'first', () async {
      final client = connect(
        left: left,
        onTokens: (tokens) async {
          await Future<void>.delayed(Duration.zero);
          // Nothing uses them before.
          expect(sent(), ['refresh 0']);
          saved.add(tokens);
        },
      );
      answerTokens(1);
      answerBooks();
      answerBooks();
      await client.booksById([1]);
      await client.booksById([1]);
      expect(sent(), ['refresh 0', 'Bearer access 1', 'Bearer access 1']);
      expect(saved.single.refreshToken, 'refresh 1');
      expect(saved.single.expiresAt, now.add(const Duration(days: 7)));
    });
  }

  testNow(
    'uses a refresh token only once for requests at the same time',
    () async {
      final client = connect(left: Duration.zero);
      answerTokens(1);
      answerBooks();
      answerBooks();
      answerBooks();
      await Future.wait([
        for (var i = 0; i < 3; i++) client.booksById([i]),
      ]);
      expect(sent().where((token) => token == 'refresh 0'), hasLength(1));
      expect(saved, hasLength(1));
    },
  );

  testNow(
    'replaces an access token that is rejected, and asks again',
    () async {
      hardcover.answer({'error': 'invalid_token'}, status: 401);
      answerTokens(1);
      answerBooks();
      expect(await connect().booksById([1]), isEmpty);
      expect(sent(), ['Bearer access 0', 'refresh 0', 'Bearer access 1']);
    },
  );

  testNow('gives up when the new access token is rejected too', () async {
    hardcover.answer({'error': 'invalid_token'}, status: 401);
    answerTokens(1);
    hardcover.answer({'error': 'invalid_token'}, status: 401);
    await expectLater(
      connect().booksById([1]),
      throwsA(isA<HardcoverUnauthorizedException>()),
    );
    expect(hardcover.requests, hasLength(3));
  });

  testNow('asks nothing anymore once the account is gone', () async {
    final client = connect(left: Duration.zero);
    hardcover.answer({'error': 'invalid_grant'}, status: 400);
    for (var i = 0; i < 2; i++) {
      await expectLater(
        client.booksById([1]),
        throwsA(isA<HardcoverUnauthorizedException>()),
      );
    }
    expect(sent(), ['refresh 0']);
    expect(saved, isEmpty);
  });

  testNow('goes on with a token that still works when it cannot be replaced '
      'now', () async {
    final client = connect(left: const Duration(minutes: 1));
    hardcover.answer({}, status: 503);
    answerBooks();
    await client.booksById([1]);
    expect(sent(), ['refresh 0', 'Bearer access 0']);

    final ended = connect(left: Duration.zero);
    hardcover.answer({}, status: 503);
    await expectLater(
      ended.booksById([1]),
      throwsA(isA<HardcoverServerException>()),
    );
  });

  testNow('fails when the tokens cannot be saved, and uses them the next '
      'time', () async {
    final client = connect(
      left: Duration.zero,
      onTokens: (_) => throw StateError('The storage is full'),
    );
    answerTokens(1);
    await expectLater(client.booksById([1]), throwsStateError);
    answerBooks();
    await client.booksById([1]);
    expect(sent(), ['refresh 0', 'Bearer access 1']);
  });

  testNow('a request that is cancelled does not stop the refresh', () async {
    final client = connect(left: Duration.zero);
    answerTokens(1);
    await expectLater(
      client.booksById([1], cancelToken: CancelToken()..cancel()),
      throwsA(isA<HardcoverCancelledException>()),
    );
    expect(saved.single.accessToken, 'access 1');
  });
}
