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

/// The connection to the listener's account of Hardcover, which is separate from the one
/// of Libro.fm. It only lets Roam read what everyone can see there.
final class Catalog {
  /// Can't connect anything if [_clientId] is empty.
  Catalog(
    this._emit, {
    required this._clientId,
    required this._tokens,
    required this._signIn,
    required this._dio,
  });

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

  /// Belongs to the access token too. Null without an account.
  String? _refreshToken;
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
        _refreshToken = json['refresh_token'] as String?;
      }
    } catch (error, stack) {
      // Android can lose the key. Connecting again makes a new one.
      report(error, stack);
    }
    _emitState();
  }

  void _emitState() => _emit(
    CatalogChanged(
      _refreshToken == null
          ? CatalogState.disconnected
          : CatalogState.connected,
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
    final HardcoverTokens(:accessToken, :refreshToken, :expiresIn) = tokens;
    if (_isStopped) {
      unawaited(_revoke(refreshToken));
      return ConnectProblem.cancelled;
    }
    try {
      await _signIn.delete();
      await _tokens.write(
        jsonEncode({
          'access_token': accessToken,
          'refresh_token': refreshToken,
          'expires_at': clock.now().add(expiresIn).millisecondsSinceEpoch,
        }),
      );
    } catch (_) {
      unawaited(_revoke(refreshToken));
      rethrow;
    }
    // While the tokens were written.
    if (_isStopped) {
      await _tokens.delete();
      unawaited(_revoke(refreshToken));
      return ConnectProblem.cancelled;
    }
    _refreshToken = refreshToken;
    _emitState();
    return null;
  }

  /// Works without a network. Hardcover hears about it if it can be reached.
  Future<void> disconnect() async {
    _isStopped = true;
    await _tokensRead;
    await _signIn.delete();
    await _tokens.delete();
    final refreshToken = _refreshToken;
    _refreshToken = null;
    if (_clientId.isNotEmpty) _emitState();
    if (refreshToken != null) unawaited(_revoke(refreshToken));
  }

  Future<void> _revoke(String token) async {
    try {
      await _auth.revoke(token);
    } on HardcoverException {
      // Nothing on this device has the token anymore, so it only stays valid. The
      // listener can also disconnect Roam on Hardcover's website.
    }
  }
}
