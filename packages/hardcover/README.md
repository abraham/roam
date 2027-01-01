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
[API key](https://hardcover.app/account/api/keys/new) with the scope `read:catalog`.
[example.dart](https://github.com/abraham/roam/blob/main/packages/hardcover/example/example.dart)
is a whole program that asks for one.

### Connecting accounts

An app for others needs an ID from
[Hardcover](https://hardcover.app/account/developer-apps). Register one without a secret,
since this package doesn't support those, or signing in with a code on another device.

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
await save(jsonEncode(tokens));

final client = HardcoverClient.connected(
  dio,
  auth: auth,
  tokens: tokens,
  onTokens: (tokens) => save(jsonEncode(tokens)),
  config: config,
);
```

The client replaces the tokens when they end, and `onTokens` has to save the new ones. The
old ones don't work anymore then, so have only one client for an account. After a restart,
`HardcoverTokens.fromJson` reads what was saved.

The system can stop your app while the browser is open. So save `jsonEncode(signIn)` before
that, and get it back with `HardcoverSignIn.fromJson`. Keep that and the tokens where others
can't read them.

### Many books

Hardcover limits how many requests an account can make, and each method says how many it
needs. With `onBatch`, you can keep what was found before a limit:

```dart
await client.booksByIsbn(
  isbns,
  onBatch: (batch) => books.addAll(batch),
);
```

### Errors

Requests that fail throw a `HardcoverException`:

| Exception | Meaning |
|---|---|
| `HardcoverUnauthorizedException` | The token doesn't work anymore, so connect the account again |
| `HardcoverForbiddenException` | The token doesn't allow this |
| `HardcoverRateLimitException` | There were too many requests. `retryAfter` says how long to wait, and `isDaily` which limit it was |
| `HardcoverQueryException` | Hardcover refused the query, so the API may have changed |
| `HardcoverFormatException` | The answer wasn't as expected, so the API may have changed |
| `HardcoverServerException` | Hardcover answered with another error |
| `HardcoverNetworkException` | Hardcover couldn't be reached |
| `HardcoverCancelledException` | The request was cancelled with its `CancelToken` |
| `HardcoverDeniedException` | The person didn't want to connect their account |
| `HardcoverSignInException` | Hardcover refused the sign-in, such as because of how your app is registered |
| `HardcoverRedirectException` | Something else than Hardcover opened the redirect URI |
