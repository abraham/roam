import 'dart:async';

import 'package:clock/clock.dart';

import 'auth.dart';
import 'exceptions.dart';

/// Where a client gets its access token from.
abstract interface class Session {
  Future<String> current();

  /// A token that came after [rejected], or the same one if there is none.
  Future<String> replace(String rejected);
}

/// A token that nobody replaces, such as an API key.
final class FixedSession implements Session {
  const FixedSession(this._token);

  final String _token;

  @override
  Future<String> current() async => _token;

  @override
  Future<String> replace(String rejected) async => _token;
}

/// The tokens of a connected account, which are replaced when they end.
final class ConnectedSession implements Session {
  ConnectedSession(this._auth, this._tokens, this._onTokens);

  /// How long before its end an access token is replaced, so it doesn't end on the way.
  static const _margin = Duration(minutes: 5);

  final HardcoverAuth _auth;
  final FutureOr<void> Function(HardcoverTokens tokens) _onTokens;
  HardcoverTokens _tokens;
  Future<void>? _refreshing;

  /// Why the account has to be connected again.
  HardcoverUnauthorizedException? _ended;

  @override
  Future<String> current() async {
    if (_ended case final ended?) throw ended;
    final left = _tokens.expiresAt.difference(clock.now());
    if (left > _margin) return _tokens.accessToken;
    try {
      await _refresh();
    } on HardcoverUnauthorizedException {
      rethrow;
    } on HardcoverException {
      // It still works for now.
      if (left <= Duration.zero) rethrow;
    }
    return _tokens.accessToken;
  }

  @override
  Future<String> replace(String rejected) async {
    if (_ended case final ended?) throw ended;
    // Another request can have replaced it already.
    if (_tokens.accessToken == rejected) await _refresh();
    return _tokens.accessToken;
  }

  /// Only one at a time: Hardcover disconnects the account if a refresh token is used
  /// twice. For the same reason, nothing can cancel it.
  Future<void> _refresh() =>
      _refreshing ??= _replace().whenComplete(() => _refreshing = null);

  Future<void> _replace() async {
    try {
      _tokens = await _auth.refresh(_tokens.refreshToken);
    } on HardcoverUnauthorizedException catch (e) {
      _ended = e;
      rethrow;
    }
    await _onTokens(_tokens);
  }
}
