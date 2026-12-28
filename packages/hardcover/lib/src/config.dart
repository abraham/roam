/// How to reach Hardcover and what to tell it about this client.
final class HardcoverConfig {
  const HardcoverConfig({
    this.apiUrl = 'https://api.hardcover.app',
    this.siteUrl = 'https://hardcover.app',
    this.userAgent = 'hardcover-dart (+https://github.com/abraham/roam)',
    this.timeout = const Duration(seconds: 35),
  });

  /// Answers queries and gives out tokens. Has to use HTTPS, except for a server on
  /// this device.
  final String apiUrl;

  /// Where people approve the access to their account.
  final String siteUrl;

  /// Identifies the app that makes the requests, which Hardcover asks for.
  final String userAgent;

  /// How long to wait for a connection, and for data to be sent or received.
  /// Hardcover itself gives up on a query after 30 seconds.
  ///
  /// Only for the timeouts that the `Dio` doesn't set itself.
  final Duration timeout;
}
