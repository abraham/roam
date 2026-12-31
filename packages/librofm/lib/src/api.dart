import 'dart:convert';

import 'package:dio/dio.dart';

import 'config.dart';
import 'exceptions.dart';
import 'json.dart';

/// Sends requests to Libro.fm and turns failures into [LibroFmException]s.
class Api {
  Api(this._dio, this._config) : _baseUrl = _checkBaseUrl(_config.baseUrl);

  final Dio _dio;
  final LibroFmConfig _config;
  final String _baseUrl;

  /// Passwords and tokens must not be sent unencrypted.
  static String _checkBaseUrl(String value) {
    final url = Uri.tryParse(value);
    final isLocal = const {'localhost', '127.0.0.1', '::1'}.contains(url?.host);
    if (url == null ||
        url.host.isEmpty ||
        url.hasQuery ||
        url.hasFragment ||
        !(url.isScheme('https') || url.isScheme('http') && isLocal)) {
      throw ArgumentError.value(value, 'baseUrl', 'must be an HTTPS URL');
    }
    return value.replaceFirst(RegExp(r'/+$'), '');
  }

  Future<Json> send(
    String method,
    String path, {
    Map<String, Object?>? query,
    Json? body,
    String? accessToken,
    CancelToken? cancelToken,
  }) async {
    final defaults = _dio.options;
    final Response<String> response;
    try {
      response = await _dio.request(
        '$_baseUrl$path',
        queryParameters: query,
        data: body,
        cancelToken: cancelToken,
        options: Options(
          method: method,
          connectTimeout: defaults.connectTimeout ?? _config.timeout,
          sendTimeout: body == null
              ? null
              : defaults.sendTimeout ?? _config.timeout,
          receiveTimeout: defaults.receiveTimeout ?? _config.timeout,
          contentType: body == null ? null : Headers.jsonContentType,
          headers: {
            'Accept': Headers.jsonContentType,
            'User-Agent': _config.userAgent,
            'X-LibroFm-AppVer': _config.appVersion,
            if (accessToken != null) 'Authorization': 'Bearer $accessToken',
          },
          // Decoded below, so the caller's transformer doesn't matter.
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
          // The API doesn't redirect, and the token must not go elsewhere.
          followRedirects: false,
        ),
      );
    } on DioException catch (e) {
      // The DioException itself has the password or token of the request.
      Error.throwWithStackTrace(
        CancelToken.isCancel(e)
            ? const LibroFmCancelledException()
            : LibroFmNetworkException(e.type.name, e.error),
        e.stackTrace,
      );
    }

    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) throw _failure(status, response);
    if (_decode(response.data) case final Json json) return json;
    throw const LibroFmFormatException('not a JSON object');
  }

  /// Makes [accessToken] unusable.
  Future<void> revoke(String accessToken, {CancelToken? cancelToken}) => send(
    'POST',
    '/oauth/revoke',
    body: {'token': accessToken},
    cancelToken: cancelToken,
  );

  static LibroFmException _failure(int status, Response<String> response) {
    final server = _header(response, 'server');
    // A timeout or too many requests says nothing about the client.
    final refused =
        status >= 400 && status < 500 && status != 408 && status != 429;
    if (server.startsWith('awselb') && refused) {
      return LibroFmBlockedException(status);
    }
    final error = _errorCode(response);
    // A proxy or a browser can hide who answered. The API itself says something.
    if (status == 401 && error == null && (response.data ?? '').isEmpty) {
      return LibroFmBlockedException(status);
    }
    if (status == 401) return LibroFmUnauthorizedException(error);
    final seconds = int.tryParse(_header(response, 'retry-after'));
    return LibroFmServerException(
      status,
      error: error,
      retryAfter: seconds == null ? null : Duration(seconds: seconds),
    );
  }

  /// Unlike `Headers.value`, accepts headers that are there more than once.
  static String _header(Response<String> response, String name) =>
      response.headers[name]?.join(', ') ?? '';

  static String? _errorCode(Response<String> response) {
    final header = _header(response, 'www-authenticate');
    final code = RegExp('error="([a-z_]+)"').firstMatch(header)?[1];
    if (code != null) return code;
    return switch (_decode(response.data)) {
      {'error': final String error} when RegExp(r'^[a-z_]+$').hasMatch(error) =>
        error,
      _ => null,
    };
  }

  static Object? _decode(String? body) {
    try {
      return jsonDecode(body ?? '');
    } on FormatException {
      return null;
    }
  }
}
