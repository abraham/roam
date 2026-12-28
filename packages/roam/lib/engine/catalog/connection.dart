import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show appBuildName;
import 'package:hardcover/hardcover.dart';
import 'package:roam/engine/accounts/accounts.dart' show TokenStore;
import 'package:roam/engine/report.dart';
import 'package:roam/model/catalog_state.dart';
import 'package:roam/model/messages.dart';

/// What lets Roam in, and until when.
typedef _Login = ({String access, String refresh, DateTime expiresAt});

/// The connection to the listener's account of Hardcover, which is separate from the one
/// of Libro.fm. It only lets Roam read what everyone can see there.
final class Connection {
  /// Can't connect anything if [_clientId] is empty.
  Connection(
    this._emit, {
    required this._clientId,
    required this._tokens,
    required this._signIn,
    required this._dio,
    required this._onConnected,
  });

  /// How long before its end an access token is replaced, so there is time to try that
  /// again.
  static const _margin = Duration(days: 1);

  /// Longer than this, Hardcover means the limit for the day.
  static const _maxWait = Duration(minutes: 1);

  /// Treats the saved access token and all answers as too old at each start, to try
  /// whether they are replaced.
  static const isExpired = bool.fromEnvironment('HARDCOVER_EXPIRED');

  /// Opens `RedirectActivity`. Hardcover only accepts exactly this.
  static final _redirectUri = Uri.parse('dev.abraham.roam:/hardcover');

  static const _config = HardcoverConfig(
    userAgent:
        'Roam/${appBuildName ?? 'dev'} (+https://github.com/abraham/roam)',
  );

  final void Function(EngineEvent) _emit;
  final String _clientId;
  final TokenStore _tokens;

  /// The sign-in that waits for the listener to come back from the browser. Android can
  /// stop the app while they are there.
  final TokenStore _signIn;
  final Dio _dio;
  final void Function() _onConnected;

  /// Null without an account.
  _Login? _login;
  Future<_Login>? _refreshing;
  Future<void>? _tokensRead;
  var _isFinishing = false;

  /// Whether that isn't wanted anymore. It still goes on until Hardcover has answered,
  /// since the account would stay connected there otherwise.
  var _isStopped = false;

  late final _auth = HardcoverAuth(
    _dio,
    clientId: _clientId,
    redirectUri: _redirectUri,
    config: _config,
  );

  void start() {
    if (_clientId.isEmpty) return;
    _tokensRead = _readTokens().whenComplete(() => _tokensRead = null);
  }

  Future<void> _readTokens() async {
    try {
      if (await _tokens.read() case final saved?) {
        final json = jsonDecode(saved) as Map<String, Object?>;
        _login = (
          access: json['access_token']! as String,
          refresh: json['refresh_token']! as String,
          expiresAt: isExpired
              ? clock.now()
              : DateTime.fromMillisecondsSinceEpoch(json['expires_at']! as int),
        );
      }
    } catch (error, stack) {
      // Android can lose the key. Connecting again makes a new one.
      report(error, stack);
    }
    _emitState();
  }

  void _emitState() => _emit(
    CatalogChanged(
      _login == null ? CatalogState.disconnected : CatalogState.connected,
    ),
  );

  /// Starts a sign-in, which goes on in the browser.
  Future<void> connect() async {
    if (_clientId.isEmpty) {
      return _emit(const CatalogConnectFailed(ConnectProblem.failed));
    }
    final HardcoverSignIn(:url, :state, :codeVerifier) = _auth.start();
    await _signIn.write(jsonEncode({'state': state, 'verifier': codeVerifier}));
    _emit(CatalogSignInReady('$url'));
  }

  /// Goes on with the sign-in after the browser opened [redirect].
  Future<void> finish(String redirect) async {
    // Its answer is on the way.
    if (_isFinishing) return;
    _isFinishing = true;
    _isStopped = false;
    ConnectProblem? problem = ConnectProblem.failed;
    try {
      problem = await _finish(redirect);
    } on HardcoverException catch (error, stack) {
      problem = switch (error) {
        HardcoverDeniedException() => ConnectProblem.cancelled,
        HardcoverNetworkException() => ConnectProblem.unreachable,
        _ => ConnectProblem.failed,
      };
      if (problem == ConnectProblem.failed) report(error, stack);
    } catch (error, stack) {
      report(error, stack);
    } finally {
      _isFinishing = false;
      if (problem != null) _emit(CatalogConnectFailed(problem));
    }
  }

  Future<ConnectProblem?> _finish(String redirect) async {
    await _tokensRead;
    final saved = await _signIn.read();
    final url = Uri.tryParse(redirect);
    // Every app and website can open the redirect URI.
    if (_clientId.isEmpty || saved == null || url == null) {
      return ConnectProblem.cancelled;
    }
    final signIn = jsonDecode(saved) as Map<String, Object?>;
    final HardcoverTokens tokens;
    try {
      tokens = await _auth.finish(
        url,
        state: signIn['state']! as String,
        codeVerifier: signIn['verifier']! as String,
      );
    } on HardcoverRedirectException {
      // It wasn't Hardcover, so the sign-in still waits.
      return ConnectProblem.cancelled;
    } on HardcoverException {
      await _signIn.delete();
      rethrow;
    }
    final login = _loginOf(tokens);
    if (_isStopped) {
      unawaited(_revoke(login));
      return ConnectProblem.cancelled;
    }
    try {
      await _signIn.delete();
      await _write(login);
    } catch (_) {
      unawaited(_revoke(login));
      rethrow;
    }
    // While the tokens were written.
    if (_isStopped) {
      await _tokens.delete();
      unawaited(_revoke(login));
      return ConnectProblem.cancelled;
    }
    _login = login;
    _emitState();
    _onConnected();
    return null;
  }

  static _Login _loginOf(HardcoverTokens tokens) => (
    access: tokens.accessToken,
    refresh: tokens.refreshToken,
    expiresAt: clock.now().add(tokens.expiresIn),
  );

  Future<void> _write(_Login login) => _tokens.write(
    jsonEncode({
      'access_token': login.access,
      'refresh_token': login.refresh,
      'expires_at': login.expiresAt.millisecondsSinceEpoch,
    }),
  );

  Future<bool> get isConnected async {
    await _tokensRead;
    return _login != null;
  }

  /// Runs one request with the account. Replaces its access token if that ends soon, or
  /// doesn't work anymore, and waits if there were too many requests.
  ///
  /// Throws a [HardcoverUnauthorizedException] if the account is gone, and a
  /// [HardcoverCancelledException] if it isn't wanted anymore.
  Future<T> ask<T>(Future<T> Function(HardcoverClient client) request) async {
    var login = await _current();
    var hasWaited = false;
    while (true) {
      try {
        return await request(
          HardcoverClient(_dio, accessToken: login.access, config: _config),
        );
      } on HardcoverUnauthorizedException {
        // Someone can have replaced it since. The new one has to work.
        final next = _login == login ? await _refresh(login) : _login;
        if (next == null || next == login) rethrow;
        login = next;
      } on HardcoverRateLimitException catch (error) {
        final wait = error.retryAfter;
        if (hasWaited || wait == null || wait > _maxWait) rethrow;
        hasWaited = true;
        await Future<void>.delayed(wait);
        if (_login == null) throw const HardcoverCancelledException();
      }
    }
  }

  Future<_Login> _current() async {
    await _tokensRead;
    final login = _login;
    if (login == null) throw const HardcoverCancelledException();
    final left = login.expiresAt.difference(clock.now());
    if (left > _margin) return login;
    try {
      return await _refresh(login);
    } on HardcoverUnauthorizedException {
      rethrow;
    } on HardcoverException {
      // Then the next time.
      if (left <= Duration.zero || _login != login) rethrow;
      return login;
    }
  }

  /// Only one at a time: Hardcover disconnects the account if a refresh token is used
  /// twice.
  Future<_Login> _refresh(_Login login) =>
      _refreshing ??= _replace(login).whenComplete(() => _refreshing = null);

  Future<_Login> _replace(_Login old) async {
    final _Login login;
    try {
      login = _loginOf(await _auth.refresh(old.refresh));
    } on HardcoverUnauthorizedException {
      // Such as after the listener disconnected Roam on Hardcover's website.
      if (_login == old) {
        _login = null;
        _emitState();
        await _tokens.delete();
      }
      rethrow;
    }
    if (_login != old) {
      // It was disconnected in the meantime.
      unawaited(_revoke(login));
      throw const HardcoverCancelledException();
    }
    _login = login;
    log('CATALOG_REFRESHED');
    try {
      await _write(login);
    } catch (error, stack) {
      // It works until the app stops. After that, the account has to be connected again.
      report(error, stack);
    }
    // It can have been disconnected while that was written.
    if (_login == null) await _tokens.delete();
    return login;
  }

  /// Works without a network. Hardcover hears about it if it can be reached.
  Future<void> disconnect() async {
    _isStopped = true;
    await _tokensRead;
    await _signIn.delete();
    await _tokens.delete();
    final login = _login;
    _login = null;
    if (_clientId.isNotEmpty) _emitState();
    if (login != null) unawaited(_revoke(login));
  }

  Future<void> _revoke(_Login login) async {
    try {
      await _auth.revoke(login.refresh);
    } on HardcoverException {
      // Nothing on this device has the token anymore, so it only stays valid. The
      // listener can also disconnect Roam on Hardcover's website.
    }
  }
}
