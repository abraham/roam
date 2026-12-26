import 'package:dio/dio.dart';

import 'api.dart';
import 'config.dart';
import 'exceptions.dart';
import 'json.dart';

/// Signs listeners in and out.
///
/// [Dio] is the transport. Add no interceptor that logs requests: they contain
/// the password and the token.
class LibroFmAuth {
  LibroFmAuth(Dio dio, {LibroFmConfig config = const LibroFmConfig()})
    : _api = Api(dio, config);

  final Api _api;

  /// Exchanges the listener's credentials for an access token.
  ///
  /// Libro.fm gives tokens no expiry date. Use one until a request throws
  /// [LibroFmUnauthorizedException].
  Future<String> signIn({
    required String email,
    required String password,
    CancelToken? cancelToken,
  }) async {
    try {
      final json = await _api.send(
        'POST',
        '/oauth/token',
        body: {
          'grant_type': 'password',
          'username': email,
          'password': password,
        },
        cancelToken: cancelToken,
      );
      return json.string('access_token');
    } on LibroFmUnauthorizedException catch (e) {
      // Problems with the client are answered with 401 too.
      if (e.error case final error? when error != 'invalid_grant') {
        throw LibroFmServerException(401, error: error);
      }
      throw const LibroFmInvalidCredentialsException();
    } on LibroFmServerException catch (e) {
      if (e.error != 'invalid_grant') rethrow;
      throw const LibroFmInvalidCredentialsException();
    }
  }

  /// Makes [accessToken] unusable. Succeeds if it already was.
  Future<void> revoke(String accessToken, {CancelToken? cancelToken}) =>
      _api.send(
        'POST',
        '/oauth/revoke',
        body: {'token': accessToken},
        cancelToken: cancelToken,
      );
}
