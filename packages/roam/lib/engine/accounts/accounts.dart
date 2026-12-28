import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show appBuildName;
import 'package:librofm/librofm.dart';
import 'package:roam/engine/accounts/token_store.dart';
import 'package:roam/engine/database/database.dart';
import 'package:roam/engine/report.dart';
import 'package:roam/model/account_state.dart';
import 'package:roam/model/load_problem.dart';
import 'package:roam/model/messages.dart';

export 'package:roam/engine/accounts/token_store.dart';

/// The account whose books are on this device, and its login.
///
/// The two are separate: without a login, the account and its books stay.
final class Accounts {
  Accounts(
    this._emit, {
    required this._database,
    required this._tokens,
    required this._dio,
    required this._onSignedIn,
    required this._onSignedOut,
  });

  /// How to talk to Libro.fm.
  static const config = LibroFmConfig(
    userAgent:
        'Roam/${appBuildName ?? 'dev'} (+https://github.com/abraham/roam)',
  );

  final void Function(EngineEvent) _emit;
  final AppDatabase _database;
  final TokenStore _tokens;
  final Dio _dio;
  final void Function() _onSignedIn;

  /// Also called when the login turned out to be missing.
  final void Function() _onSignedOut;

  ({LibroFmClient client, String token})? _login;
  Future<void>? _tokenRead;
  var _isSigningIn = false;

  /// Of the sign-in that is running, if any.
  var _signInToken = CancelToken();

  bool get hasAccount => _database.readAccount() != null;

  /// Also true while the token is being read.
  bool get isSignedIn => _login != null || _tokenRead != null;

  /// Whether what [client] was asked for still belongs on this device.
  bool isCurrent(LibroFmClient client) => identical(client, _login?.client);

  /// Says who the account is right away, and reads the token after that.
  void start() {
    final account = _database.readAccount();
    if (account == null) return _emit(const AccountChanged(NoAccount()));
    _emit(AccountChanged(HasAccount(account.email, isSignedIn: true)));
    _tokenRead = _readToken().whenComplete(() => _tokenRead = null);
  }

  Future<void> _readToken() async {
    String? token;
    try {
      token = await _tokens.read();
    } catch (error, stack) {
      // Android can lose the key. Signing in again makes a new one.
      report(error, stack);
    }
    token == null ? _forgetLogin() : _login = _loginWith(token);
  }

  /// Everything else stays as it is.
  void _forgetLogin() {
    _login = null;
    if (_database.readAccount() case final account?) {
      _emit(AccountChanged(HasAccount(account.email, isSignedIn: false)));
    }
    _onSignedOut();
  }

  Future<void> _deleteToken() async {
    try {
      await _tokens.delete();
    } catch (error, stack) {
      report(error, stack);
    }
  }

  ({LibroFmClient client, String token}) _loginWith(String token) => (
    client: LibroFmClient(_dio, accessToken: token, config: config),
    token: token,
  );

  /// The client of the account, or null if it isn't signed in.
  Future<LibroFmClient?> client() async {
    await _tokenRead;
    return _login?.client;
  }

  /// Runs [request] with the login, and returns why that didn't work, or null.
  Future<LoadProblem?> ask(
    Future<void> Function(LibroFmClient client) request,
  ) async {
    final client = await this.client();
    if (client == null) return LoadProblem.signedOut;
    try {
      await request(client);
      return null;
    } on LibroFmCancelledException {
      return LoadProblem.signedOut;
    } on LibroFmUnauthorizedException {
      await reject(client);
      return LoadProblem.signedOut;
    } on LibroFmNetworkException {
      return LoadProblem.unreachable;
    } on LibroFmBlockedException {
      return LoadProblem.refused;
    } on LibroFmException {
      return LoadProblem.failed;
    }
  }

  /// Forgets the login of [client], because Libro.fm doesn't accept it anymore.
  Future<void> reject(LibroFmClient client) async {
    // The listener can have signed in again since the request started.
    if (!isCurrent(client)) return;
    _forgetLogin();
    await _deleteToken();
  }

  /// Works without a network. Libro.fm hears about it if it can be reached.
  Future<void> signOut() async {
    _signInToken.cancel();
    await _tokenRead;
    final login = _login;
    _forgetLogin();
    await _deleteToken();
    if (login != null) unawaited(_revoke(login.token));
  }

  Future<void> _revoke(String token) async {
    try {
      await LibroFmAuth(_dio, config: config).revoke(token);
    } on LibroFmException {
      // Nothing on this device has the token anymore, so it only stays valid.
    }
  }

  Future<void> signIn(String email, String password) async {
    if (_isSigningIn) return;
    _isSigningIn = true;
    _signInToken = CancelToken();
    SignInProblem? problem = SignInProblem.failed;
    try {
      problem = await _signIn(email.trim(), password);
    } on LibroFmException catch (error) {
      problem = switch (error) {
        LibroFmInvalidCredentialsException() => SignInProblem.wrongCredentials,
        LibroFmNetworkException() => SignInProblem.unreachable,
        LibroFmBlockedException() => SignInProblem.refused,
        _ => SignInProblem.failed,
      };
    } catch (error, stack) {
      report(error, stack);
    } finally {
      _isSigningIn = false;
      if (problem != null) _emit(SignInFailed(problem));
    }
    if (problem == null) _onSignedIn();
  }

  Future<SignInProblem?> _signIn(String email, String password) async {
    final cancelToken = _signInToken;
    await _tokenRead;
    final token = await LibroFmAuth(
      _dio,
      config: config,
    ).signIn(email: email, password: password, cancelToken: cancelToken);
    final login = _loginWith(token);
    final id = await login.client.accountId(cancelToken: cancelToken);

    final account = _database.readAccount();
    if (account != null && account.id != id) {
      await _revoke(token);
      return SignInProblem.otherAccount;
    }
    // The account first: without a token, it can still sign in again.
    _database.writeAccount((id: id, email: email));
    await _tokens.write(token);
    if (cancelToken.isCancelled) {
      // The account was removed while the token was written.
      await _deleteToken();
      await _revoke(token);
      return SignInProblem.failed;
    }
    _login = login;
    _emit(AccountChanged(HasAccount(email, isSignedIn: true)));
    return null;
  }
}
