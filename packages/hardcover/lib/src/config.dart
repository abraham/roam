/// How to reach Hardcover and what to tell it about this client.
final class HardcoverConfig {
  const HardcoverConfig({
    required this.userAgent,
    this.apiUrl = 'https://api.hardcover.app',
    this.siteUrl = 'https://hardcover.app',
    this.timeout = const Duration(seconds: 35),
  });

  /// Identifies the app that makes the requests, which Hardcover asks for, and how to
  /// reach whoever makes it, such as `my_app (+https://example.com)`.
  final String userAgent;

  /// Answers queries and gives out tokens: Hardcover, or a proxy for it, which can have a
  /// path.
  ///
  /// The proxy gets the tokens, so only use your own. Has to use HTTPS, except for a
  /// server on this device.
  final String apiUrl;

  /// Where people approve the access to their account.
  final String siteUrl;

  /// How long to wait for a connection, and for data to be sent or received.
  /// Hardcover itself gives up on a query after 30 seconds.
  ///
  /// Only for the timeouts that the `Dio` doesn't set itself.
  final Duration timeout;
}
