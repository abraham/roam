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
  ///
  /// Browsers send their own instead, so a proxy for them has to set this.
  final String userAgent;

  /// Where to send requests: Libro.fm, or a proxy for it, which can have a path. Web apps
  /// need one, since Libro.fm refuses requests from other sites.
  ///
  /// The proxy gets passwords and access tokens, so only use your own. Has to use HTTPS,
  /// except for a server on this device.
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
