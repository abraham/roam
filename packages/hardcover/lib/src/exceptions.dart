/// Anything that can go wrong while using Hardcover.
///
/// Messages never contain tokens or codes.
sealed class HardcoverException implements Exception {
  const HardcoverException();
}

/// Hardcover could not be reached or did not answer in time.
final class HardcoverNetworkException extends HardcoverException {
  const HardcoverNetworkException(this.reason, [this.cause]);

  final String reason;

  /// The underlying error, such as a `SocketException`.
  final Object? cause;

  @override
  String toString() => 'Hardcover could not be reached: $reason';
}

/// The request was cancelled with its `CancelToken`.
final class HardcoverCancelledException extends HardcoverException {
  const HardcoverCancelledException();

  @override
  String toString() => 'The request to Hardcover was cancelled';
}

/// The person didn't want to connect their account.
final class HardcoverDeniedException extends HardcoverException {
  const HardcoverDeniedException();

  @override
  String toString() => 'Access to the Hardcover account was denied';
}

/// What came back from the browser isn't the answer to this sign-in.
final class HardcoverRedirectException extends HardcoverException {
  const HardcoverRedirectException(this.problem);

  final String problem;

  @override
  String toString() => 'Unexpected answer to the Hardcover sign-in: $problem';
}

/// Hardcover refused the sign-in itself, such as because the app isn't registered for it.
///
/// Starting again doesn't help.
final class HardcoverSignInException extends HardcoverException {
  const HardcoverSignInException([this.error]);

  /// The OAuth error code, such as `invalid_scope`, if there was one.
  final String? error;

  @override
  String toString() =>
      'Hardcover refused the sign-in${error == null ? '' : ' ($error)'}';
}

/// The token is no longer valid.
///
/// An access token can be refreshed. If that fails with this too, the account has to be
/// connected again.
final class HardcoverUnauthorizedException extends HardcoverException {
  const HardcoverUnauthorizedException([this.error]);

  /// The OAuth error code, if there was one.
  final String? error;

  @override
  String toString() => 'Hardcover rejected the token';
}

/// The token doesn't allow this.
final class HardcoverForbiddenException extends HardcoverException {
  const HardcoverForbiddenException({this.error, this.scope});

  /// Such as `insufficient_scope`.
  final String? error;

  /// What the token is missing, if Hardcover said so.
  final String? scope;

  @override
  String toString() =>
      'Hardcover does not allow this${error == null ? '' : ' ($error)'}'
      '${scope == null ? '' : ', it needs $scope'}';
}

/// There were too many requests.
///
/// An account has a limit for each minute and each day, which all of its apps share.
final class HardcoverRateLimitException extends HardcoverException {
  const HardcoverRateLimitException({this.retryAfter, this.isDaily = false});

  /// How long to wait before trying again, if Hardcover said so.
  final Duration? retryAfter;

  /// Whether it is the limit for the day, which ends at midnight UTC. Otherwise, it is the
  /// one for the minute.
  final bool isDaily;

  @override
  String toString() =>
      'Too many requests to Hardcover${isDaily ? ' today' : ''}'
      '${retryAfter == null ? '' : ', wait ${retryAfter!.inSeconds} seconds'}';
}

/// Hardcover didn't accept a query.
///
/// The API is in beta, so this can be because its catalog changed.
final class HardcoverQueryException extends HardcoverException {
  const HardcoverQueryException(this.message, {this.code});

  final String message;

  /// Such as `validation-failed`.
  final String? code;

  @override
  String toString() =>
      'Hardcover refused the query${code == null ? '' : ' ($code)'}: $message';
}

/// Hardcover answered with an error that has no exception of its own.
final class HardcoverServerException extends HardcoverException {
  const HardcoverServerException(this.statusCode, {this.error});

  final int statusCode;

  /// The error code, if there was one.
  final String? error;

  @override
  String toString() =>
      'Hardcover answered with $statusCode${error == null ? '' : ' ($error)'}';
}

/// Hardcover's answer was not in the expected format.
final class HardcoverFormatException extends HardcoverException {
  const HardcoverFormatException(this.problem);

  final String problem;

  @override
  String toString() => 'Unexpected answer from Hardcover: $problem';
}
