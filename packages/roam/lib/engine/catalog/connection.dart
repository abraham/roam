import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart' show appBuildName;
import 'package:hardcover/hardcover.dart';
import 'package:roam/engine/accounts/accounts.dart' show TokenStore;
import 'package:roam/engine/report.dart';
import 'package:roam/model/catalog_state.dart';
import 'package:roam/model/messages.dart';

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

  /// Null without an account. There is only one at a time, since it replaces the tokens
  /// itself: Hardcover disconnects the account if a refresh token is used twice.
  HardcoverClient? _client;

  /// Those that [_client] uses.
  HardcoverTokens? _current;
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
        _use(_parse(saved));
      }
    } catch (error, stack) {
      // Android can lose the key. Connecting again makes a new one.
      report(error, stack);
    }
    _emitState();
  }

  static HardcoverTokens _parse(String saved) {
    final json = jsonDecode(saved) as Map<String, Object?>;
    return HardcoverTokens.fromJson({
      ...json,
      if (isExpired)
        'expires_at': clock.now().toUtc().toIso8601String()
      // Up to version 0.2.0.
      else if (json['expires_at'] case final int milliseconds)
        'expires_at': DateTime.fromMillisecondsSinceEpoch(
          milliseconds,
          isUtc: true,
        ).toIso8601String(),
    });
  }

  void _use(HardcoverTokens tokens) {
    late final HardcoverClient client;
    client = HardcoverClient.connected(
      _dio,
      auth: _auth,
      tokens: tokens,
      onTokens: (tokens) => _replace(client, tokens),
      config: _config,
    );
    _client = client;
    _current = tokens;
  }

  void _emitState() => _emit(
    CatalogChanged(
      _client == null ? CatalogState.disconnected : CatalogState.connected,
    ),
  );

  /// Starts a sign-in, which goes on in the browser.
  Future<void> connect() async {
    if (_clientId.isEmpty) {
      return _emit(const CatalogConnectFailed(ConnectProblem.failed));
    }
    final signIn = _auth.start();
    await _signIn.write(jsonEncode(signIn));
    _emit(CatalogSignInReady('${signIn.url}'));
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
    final signIn = HardcoverSignIn.fromJson(
      jsonDecode(saved) as Map<String, Object?>,
    );
    final HardcoverTokens tokens;
    try {
      tokens = await _auth.finish(url, signIn);
    } on HardcoverRedirectException {
      // It wasn't Hardcover, so the sign-in still waits.
      return ConnectProblem.cancelled;
    } on HardcoverException {
      await _signIn.delete();
      rethrow;
    }
    if (_isStopped) {
      unawaited(_revoke(tokens));
      return ConnectProblem.cancelled;
    }
    try {
      await _signIn.delete();
      await _write(tokens);
    } catch (_) {
      unawaited(_revoke(tokens));
      rethrow;
    }
    // While the tokens were written.
    if (_isStopped) {
      await _tokens.delete();
      unawaited(_revoke(tokens));
      return ConnectProblem.cancelled;
    }
    _use(tokens);
    _emitState();
    _onConnected();
    return null;
  }

  Future<void> _write(HardcoverTokens tokens) =>
      _tokens.write(jsonEncode(tokens));

  Future<bool> get isConnected async {
    await _tokensRead;
    return _client != null;
  }

  /// Runs one request with the account, and waits if there were too many. [request] is
  /// called again after that.
  ///
  /// Throws a [HardcoverUnauthorizedException] if the account is gone, and a
  /// [HardcoverCancelledException] if it isn't wanted anymore.
  Future<T> ask<T>(Future<T> Function(HardcoverClient client) request) async {
    await _tokensRead;
    final client = _client;
    if (client == null) throw const HardcoverCancelledException();
    var hasWaited = false;
    while (true) {
      try {
        return await request(client);
      } on HardcoverUnauthorizedException catch (error) {
        // Only then, its tokens can't be replaced anymore.
        if (error.error == 'invalid_grant') await _forget(client);
        rethrow;
      } on HardcoverRateLimitException catch (error) {
        final wait = error.retryAfter;
        if (hasWaited || wait == null || wait > _maxWait) rethrow;
        hasWaited = true;
        await Future<void>.delayed(wait);
        if (_client != client) throw const HardcoverCancelledException();
      }
    }
  }

  /// Such as after the listener disconnected Roam on Hardcover's website.
  Future<void> _forget(HardcoverClient client) async {
    if (_client != client) return;
    _client = null;
    _current = null;
    _emitState();
    await _tokens.delete();
  }

  /// Saves what [client] got instead of its tokens before.
  Future<void> _replace(HardcoverClient client, HardcoverTokens tokens) async {
    if (_client != client) {
      // It was disconnected in the meantime.
      unawaited(_revoke(tokens));
      throw const HardcoverCancelledException();
    }
    _current = tokens;
    log('CATALOG_REFRESHED');
    try {
      await _write(tokens);
    } catch (error, stack) {
      // It works until the app stops. After that, the account has to be connected again.
      report(error, stack);
    }
    // It can have been disconnected while that was written.
    if (_client == null) await _tokens.delete();
  }

  /// Works without a network. Hardcover hears about it if it can be reached.
  Future<void> disconnect() async {
    _isStopped = true;
    await _tokensRead;
    await _signIn.delete();
    await _tokens.delete();
    final tokens = _current;
    _client = null;
    _current = null;
    if (_clientId.isNotEmpty) _emitState();
    if (tokens != null) unawaited(_revoke(tokens));
  }

  Future<void> _revoke(HardcoverTokens tokens) async {
    try {
      await _auth.revoke(tokens.refreshToken);
    } on HardcoverException {
      // Nothing on this device has the token anymore, so it only stays valid. The
      // listener can also disconnect Roam on Hardcover's website.
    }
  }
}
