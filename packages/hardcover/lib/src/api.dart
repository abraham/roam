import 'dart:convert';

import 'package:dio/dio.dart';

import 'config.dart';
import 'exceptions.dart';
import 'json.dart';

/// Sends requests to Hardcover and turns failures into [HardcoverException]s.
class Api {
  Api(this._dio, this._config) : _url = checkUrl(_config.apiUrl);

  final Dio _dio;
  final HardcoverConfig _config;
  final String _url;

  /// Tokens must not be sent unencrypted.
  static String checkUrl(String value) {
    final url = Uri.tryParse(value);
    final isLocal = const {'localhost', '127.0.0.1', '::1'}.contains(url?.host);
    if (url == null ||
        url.host.isEmpty ||
        url.hasQuery ||
        url.hasFragment ||
        !(url.isScheme('https') || url.isScheme('http') && isLocal)) {
      throw ArgumentError.value(value, 'url', 'must be an HTTPS URL');
    }
    return value.replaceFirst(RegExp(r'/+$'), '');
  }

  /// Returns the data of a GraphQL query.
  Future<Json> query(
    String query,
    Json variables, {
    required String accessToken,
    CancelToken? cancelToken,
  }) async {
    final response = await _post(
      '/v1/graphql',
      {'query': query, 'variables': variables},
      contentType: Headers.jsonContentType,
      accessToken: accessToken,
      cancelToken: cancelToken,
    );
    final json = _decode(response.data);
    // An error in a query is still answered with 200.
    if (json case {'errors': [final Object? error, ...]}) {
      throw switch (error) {
        {'message': final String message, 'extensions': final Json details} =>
          HardcoverQueryException(
            message,
            code: details.optionalString('code'),
          ),
        {'message': final String message} => HardcoverQueryException(message),
        _ => const HardcoverQueryException('unknown'),
      };
    }
    if (json case {'data': final Json data}) return data;
    throw const HardcoverFormatException('there is no data');
  }

  /// Sends a form to an OAuth endpoint.
  ///
  /// The answer is null if it isn't JSON, which OAuth allows where there is nothing to
  /// say.
  Future<Json?> submit(
    String path,
    Map<String, String> form, {
    CancelToken? cancelToken,
  }) async {
    final response = await _post(
      path,
      form,
      contentType: Headers.formUrlEncodedContentType,
      cancelToken: cancelToken,
    );
    return switch (_decode(response.data)) {
      final Json json => json,
      _ => null,
    };
  }

  Future<Response<String>> _post(
    String path,
    Object body, {
    required String contentType,
    String? accessToken,
    CancelToken? cancelToken,
  }) async {
    final defaults = _dio.options;
    final Response<String> response;
    try {
      response = await _dio.request(
        '$_url$path',
        data: body,
        cancelToken: cancelToken,
        options: Options(
          method: 'POST',
          connectTimeout: defaults.connectTimeout ?? _config.timeout,
          sendTimeout: defaults.sendTimeout ?? _config.timeout,
          receiveTimeout: defaults.receiveTimeout ?? _config.timeout,
          contentType: contentType,
          headers: {
            'Accept': Headers.jsonContentType,
            'User-Agent': _config.userAgent,
            if (accessToken != null) 'Authorization': 'Bearer $accessToken',
          },
          // Decoded here, so the caller's transformer doesn't matter.
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
          // The API doesn't redirect, and the token must not go elsewhere.
          followRedirects: false,
        ),
      );
    } on DioException catch (e) {
      // The DioException itself has the token of the request.
      Error.throwWithStackTrace(
        CancelToken.isCancel(e)
            ? const HardcoverCancelledException()
            : HardcoverNetworkException(e.type.name, e.error),
        e.stackTrace,
      );
    }
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) throw _failure(status, response);
    return response;
  }

  static HardcoverException _failure(int status, Response<String> response) {
    final json = switch (_decode(response.data)) {
      final Json json => json,
      _ => const <String, Object?>{},
    };
    final error = _errorCode(json);
    if (status == 429) {
      final header = response.headers['retry-after']?.firstOrNull ?? '';
      final seconds = int.tryParse(header);
      return HardcoverRateLimitException(
        retryAfter: seconds == null ? null : Duration(seconds: seconds),
        isDaily: _isDailyLimit(response.headers),
      );
    }
    // A refresh token that was used or revoked is answered with 400.
    if (status == 401 || error == 'invalid_grant') {
      return HardcoverUnauthorizedException(error);
    }
    if (status == 403) {
      return HardcoverForbiddenException(
        error: error,
        scope: json.optionalString('scope'),
      );
    }
    return HardcoverServerException(status, error: error);
  }

  /// Hardcover says what is left of each limit, such as `"daily";r=0;t=51234`.
  static bool _isDailyLimit(Headers headers) =>
      RegExp(
        r'"daily";(?:[^,]*;)?\s*r=0\s*(?:[;,]|$)',
      ).hasMatch(headers['ratelimit']?.join(', ') ?? '') ||
      headers['x-ratelimit-daily-remaining']?.firstOrNull == '0';

  /// Leaves out other text, since nothing says what could be in it.
  static String? _errorCode(Json json) {
    final error = switch (json) {
      {'error': final String error} => error,
      {'errors': [final String error, ...]} => error,
      _ => null,
    };
    return error != null && RegExp(r'^[a-z_]+$').hasMatch(error) ? error : null;
  }

  static Object? _decode(String? body) {
    try {
      return jsonDecode(body ?? '');
    } on FormatException {
      return null;
    }
  }
}
