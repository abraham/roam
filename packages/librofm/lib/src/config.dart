import 'exceptions.dart';

/// How to reach Libro.fm and what to tell it about this client.
final class LibroFmConfig {
  const LibroFmConfig({
    required this.userAgent,
    this.baseUrl = 'https://libro.fm',
    this.appVersion = '7.38.2',
    this.timeout = const Duration(seconds: 30),
  });

  /// Identifies the app that makes the requests, and how to reach whoever makes it,
  /// such as `my_app (+https://example.com)`.
  final String userAgent;

  /// Has to use HTTPS, except for a server on this device.
  final String baseUrl;

  /// The version of Libro.fm's own Android app to be compatible with.
  ///
  /// Libro.fm refuses sign-ins without a version it accepts. When it stops
  /// accepting this one, requests throw [LibroFmBlockedException].
  final String appVersion;

  /// How long to wait for a connection, and for data to be sent or received.
  ///
  /// Only for the timeouts that the `Dio` doesn't set itself.
  final Duration timeout;
}
