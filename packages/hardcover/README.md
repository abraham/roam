# hardcover

An unofficial, read-only Dart client for the book catalog of
[Hardcover](https://hardcover.app). It is not affiliated with, endorsed by, or sponsored by
Hardcover.

It can:

- find books by ISBN, title, or ID, or search for them
- get a series with all of its books in order
- get the books of an author
- connect the accounts of the people who use your app, with OAuth

It changes nothing at Hardcover, and reads nothing about an account.

## Before you use it

Hardcover's API is in beta, and has rules for what you can do with it and its data. Read
them first:

- [Getting started with the API](https://docs.hardcover.app/api/getting-started/)
- [OAuth](https://docs.hardcover.app/api/oauth/)
- [Policies](https://hardcover.app/pages/policies)

## Use

```sh
dart pub add hardcover
```

It sends its requests with the `Dio` that you give it. To set that up, such as for a proxy,
add [dio](https://pub.dev/packages/dio) too.

```dart
import 'package:hardcover/hardcover.dart';

Future<void> printSeries(String accessToken, String isbn) async {
  final client = HardcoverClient(
    Dio(),
    accessToken: accessToken,
    // Says which app is asking, and how to reach you.
    config: const HardcoverConfig(
      userAgent: 'my_app (+https://example.com)',
    ),
  );

  final books = await client.booksByIsbn([isbn]);
  final place = books[isbn]?.series.firstOrNull;
  if (place == null) return;

  final series = await client.series(place.seriesId);
  for (final SeriesEntry(:label, :book) in series?.books ?? const []) {
    print('$label: ${book.title}');
  }
}
```

For a script of your own, the access token can be an
[API key](https://hardcover.app/account/api/keys/new) with the scope `read:catalog`. Leave
out `Bearer` at its start.
[example.dart](https://github.com/abraham/roam/blob/main/packages/hardcover/example/example.dart)
is a whole program that asks for one.

### Connecting accounts

An app for others needs an ID from
[Hardcover](https://hardcover.app/account/developer-apps). Register one without a secret.

```dart
final auth = HardcoverAuth(
  dio,
  clientId: 'the ID of your app',
  redirectUri: Uri.parse('com.example.app:/hardcover'),
  config: config,
);

// Open signIn.url in a browser.
final signIn = auth.start();

// Later, with the URI that Hardcover opened.
final tokens = await auth.finish(redirect, signIn);
```

The system can stop your app while the browser is open. So save `jsonEncode(signIn)` before
that, and get it back with `HardcoverSignIn.fromJson`.

Save that and the tokens where others can't read them. `tokens.expiresIn` is how long the access
token works. After that, `auth.refresh` exchanges the refresh token for new ones. Each
refresh token works only once, so never refresh twice at the same time.

### Errors

Requests that fail throw a `HardcoverException`:

| Exception | Meaning |
|---|---|
| `HardcoverUnauthorizedException` | The token doesn't work anymore. Refresh it, or connect the account again |
| `HardcoverForbiddenException` | The token doesn't allow this |
| `HardcoverRateLimitException` | There were too many requests. `retryAfter` says how long to wait |
| `HardcoverQueryException` | Hardcover refused the query, so the API may have changed |
| `HardcoverFormatException` | The answer wasn't as expected, so the API may have changed |
| `HardcoverServerException` | Hardcover answered with another error |
| `HardcoverNetworkException` | Hardcover couldn't be reached |
| `HardcoverCancelledException` | The request was cancelled with its `CancelToken` |
| `HardcoverDeniedException` | The person didn't want to connect their account |
| `HardcoverRedirectException` | Something else than Hardcover opened the redirect URI |
