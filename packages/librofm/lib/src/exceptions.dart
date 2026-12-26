/// Anything that can go wrong while using Libro.fm.
///
/// Messages never contain passwords, tokens, or signed links.
sealed class LibroFmException implements Exception {
  const LibroFmException();
}

/// Libro.fm could not be reached or did not answer in time.
final class LibroFmNetworkException extends LibroFmException {
  const LibroFmNetworkException(this.reason, [this.cause]);

  final String reason;

  /// The underlying error, such as a `SocketException`.
  final Object? cause;

  @override
  String toString() => 'Libro.fm could not be reached: $reason';
}

/// The request was cancelled with its `CancelToken`.
final class LibroFmCancelledException extends LibroFmException {
  const LibroFmCancelledException();

  @override
  String toString() => 'The request to Libro.fm was cancelled';
}

/// The email or password is wrong.
final class LibroFmInvalidCredentialsException extends LibroFmException {
  const LibroFmInvalidCredentialsException();

  @override
  String toString() => 'Libro.fm rejected the email or password';
}

/// The access token is no longer valid, so the listener has to sign in again.
final class LibroFmUnauthorizedException extends LibroFmException {
  const LibroFmUnauthorizedException([this.error]);

  /// The OAuth error code, if there was one.
  final String? error;

  @override
  String toString() => 'Libro.fm rejected the access token';
}

/// Libro.fm's load balancer refused the request before it reached the API.
///
/// This says nothing about the access token. The likely cause is that
/// `LibroFmConfig.appVersion` is too old.
final class LibroFmBlockedException extends LibroFmException {
  const LibroFmBlockedException(this.statusCode);

  final int statusCode;

  @override
  String toString() => 'Libro.fm does not accept this client ($statusCode)';
}

/// Libro.fm answered with an error that has no exception of its own.
final class LibroFmServerException extends LibroFmException {
  const LibroFmServerException(this.statusCode, {this.error, this.retryAfter});

  final int statusCode;

  /// The OAuth error code, if there was one.
  final String? error;

  /// How long to wait before trying again, if Libro.fm said so.
  final Duration? retryAfter;

  @override
  String toString() =>
      'Libro.fm answered with $statusCode${error == null ? '' : ' ($error)'}';
}

/// Libro.fm's answer was not in the expected format.
final class LibroFmFormatException extends LibroFmException {
  const LibroFmFormatException(this.problem);

  final String problem;

  @override
  String toString() => 'Unexpected answer from Libro.fm: $problem';
}
