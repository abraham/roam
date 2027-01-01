import 'dart:convert';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import 'api.dart';
import 'config.dart';
import 'exceptions.dart';
import 'json.dart';

/// What is needed to use an account. Save [toJson] where others can't read it.
final class HardcoverTokens {
  const HardcoverTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });

  /// Reads what [toJson] returned. Throws a [FormatException] for anything else.
  factory HardcoverTokens.fromJson(Map<String, Object?> json) => switch (json) {
    {
      'access_token': final String accessToken,
      'refresh_token': final String refreshToken,
      'expires_at': final String expiresAt,
    } =>
      HardcoverTokens(
        accessToken: accessToken,
        refreshToken: refreshToken,
        expiresAt: DateTime.parse(expiresAt),
      ),
    _ => throw const FormatException('Not saved tokens'),
  };

  final String accessToken;

  /// Works once. Each use returns another one, which has to be saved.
  final String refreshToken;

  /// When [accessToken] stops working.
  final DateTime expiresAt;

  /// For `jsonEncode`. It has the tokens.
  Map<String, String> toJson() => {
    'access_token': accessToken,
    'refresh_token': refreshToken,
    'expires_at': expiresAt.toUtc().toIso8601String(),
  };

  Object get _values => (accessToken, refreshToken, expiresAt);

  @override
  bool operator ==(Object other) =>
      other is HardcoverTokens && _values == other._values;

  @override
  int get hashCode => _values.hashCode;

  /// Without the tokens, since this can end up in a log.
  @override
  String toString() => 'HardcoverTokens(expiresAt: $expiresAt)';
}

/// A sign-in that waits for the person to come back from the browser.
///
/// The app can be stopped while they are there, so save [toJson] where others can't read
/// it. Delete it after that.
final class HardcoverSignIn {
  const HardcoverSignIn({
    required this.url,
    required this.state,
    required this.codeVerifier,
  });

  /// Reads what [toJson] returned. Throws a [FormatException] for anything else.
  factory HardcoverSignIn.fromJson(Map<String, Object?> json) => switch (json) {
    {
      'url': final String url,
      'state': final String state,
      'code_verifier': final String codeVerifier,
    } =>
      HardcoverSignIn(
        url: Uri.parse(url),
        state: state,
        codeVerifier: codeVerifier,
      ),
    _ => throw const FormatException('Not a saved sign-in'),
  };

  /// The page to open in a browser.
  final Uri url;

  /// Comes back with the answer, to know that it belongs to this sign-in.
  final String state;

  /// Proves that the app that finishes the sign-in is the one that started it.
  final String codeVerifier;

  /// Everything that [HardcoverAuth.finish] needs, for `jsonEncode`. It has secrets.
  Map<String, String> toJson() => {
    'url': '$url',
    'state': state,
    'code_verifier': codeVerifier,
  };

  Object get _values => (url, state, codeVerifier);

  @override
  bool operator ==(Object other) =>
      other is HardcoverSignIn && _values == other._values;

  @override
  int get hashCode => _values.hashCode;

  /// Without what is secret, since this can end up in a log.
  @override
  String toString() => 'HardcoverSignIn(${url.host})';
}

/// Connects and disconnects accounts, with OAuth 2 and PKCE.
///
/// Add no interceptor to [Dio] that logs requests: they contain tokens.
class HardcoverAuth {
  /// [clientId] and [redirectUri] are those of an app that is registered at
  /// https://hardcover.app/account/developer-apps as a mobile app, so it has no secret.
  HardcoverAuth(
    Dio dio, {
    required this._clientId,
    required this._redirectUri,
    required HardcoverConfig config,
  }) : _api = Api(dio, config),
       _siteUrl = Api.checkUrl(config.siteUrl);

  /// Only reads what everyone can see: no library, reviews, or profile.
  static const _scope = 'read:catalog';

  /// Who Hardcover says it is, also if requests go to a proxy.
  static const _issuer = 'https://api.hardcover.app';

  static final _random = Random.secure();

  final Api _api;
  final String _clientId;
  final Uri _redirectUri;
  final String _siteUrl;

  /// Starts a sign-in. Hardcover asks the person whether to allow it, and then opens the
  /// redirect URI, which [finish] needs.
  HardcoverSignIn start() {
    final state = _secret();
    final codeVerifier = _secret();
    return HardcoverSignIn(
      url: Uri.parse('$_siteUrl/oauth2/authorize').replace(
        queryParameters: {
          'response_type': 'code',
          'client_id': _clientId,
          'redirect_uri': '$_redirectUri',
          'state': state,
          'code_challenge': codeChallenge(codeVerifier),
          'code_challenge_method': 'S256',
          'scope': _scope,
        },
      ),
      state: state,
      codeVerifier: codeVerifier,
    );
  }

  /// Exchanges what is in [redirect] for tokens. [signIn] is what [start] returned.
  ///
  /// Throws a [HardcoverDeniedException] if the person said no, a
  /// [HardcoverSignInException] if Hardcover did, and a [HardcoverRedirectException] if
  /// something else opened the redirect URI. The sign-in still waits after that one.
  Future<HardcoverTokens> finish(
    Uri redirect,
    HardcoverSignIn signIn, {
    CancelToken? cancelToken,
  }) async {
    final answer = redirect.queryParameters;
    if (answer['state'] != signIn.state) {
      throw const HardcoverRedirectException('the state is wrong');
    }
    if (answer['iss'] != _issuer) {
      throw const HardcoverRedirectException('the issuer is wrong');
    }
    if (answer['error'] case final error?) {
      if (error == 'access_denied') throw const HardcoverDeniedException();
      throw HardcoverSignInException(
        RegExp(r'^[a-z_]+$').hasMatch(error) ? error : null,
      );
    }
    final code = answer['code'] ?? '';
    if (code.isEmpty) {
      throw const HardcoverRedirectException('there is no code');
    }
    return _tokens({
      'grant_type': 'authorization_code',
      'code': code,
      'redirect_uri': '$_redirectUri',
      'code_verifier': signIn.codeVerifier,
    }, cancelToken);
  }

  /// Exchanges a refresh token for new tokens. Save them before anything else.
  /// `HardcoverClient.connected` does this by itself.
  ///
  /// Never use the same refresh token twice, not even at the same time: Hardcover takes
  /// that for a stolen one, and disconnects the account. If this fails without an
  /// answer, the token can have been used already.
  ///
  /// Throws a [HardcoverUnauthorizedException] if the account has to be connected again.
  Future<HardcoverTokens> refresh(
    String refreshToken, {
    CancelToken? cancelToken,
  }) => _tokens({
    'grant_type': 'refresh_token',
    'refresh_token': refreshToken,
  }, cancelToken);

  /// Disconnects the account. Either of its tokens does that for both.
  Future<void> revoke(String token, {CancelToken? cancelToken}) => _api.submit(
    '/oauth2/revoke',
    {'token': token, 'client_id': _clientId},
    cancelToken: cancelToken,
  );

  Future<HardcoverTokens> _tokens(
    Map<String, String> form,
    CancelToken? cancelToken,
  ) async {
    final Json? json;
    try {
      json = await _api.submit('/oauth2/token', {
        ...form,
        'client_id': _clientId,
      }, cancelToken: cancelToken);
    } on HardcoverUnauthorizedException catch (e) {
      // Connecting again doesn't help if it is about the app, such as `invalid_client`.
      if (e.error == 'invalid_grant') rethrow;
      throw HardcoverServerException(401, error: e.error);
    }
    if (json == null) throw const HardcoverFormatException('not JSON');
    return HardcoverTokens(
      accessToken: json.string('access_token'),
      refreshToken: json.string('refresh_token'),
      expiresAt: clock.now().toUtc().add(
        Duration(seconds: json.integer('expires_in')),
      ),
    );
  }

  static String _secret() =>
      _encode([for (var i = 0; i < 32; i++) _random.nextInt(256)]);
}

/// Proves later that the app with [codeVerifier] is the one that started the sign-in.
String codeChallenge(String codeVerifier) =>
    _encode(sha256.convert(ascii.encode(codeVerifier)).bytes);

String _encode(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
