# librofm

An unofficial Dart client for [Libro.fm](https://libro.fm). It is not affiliated with,
endorsed by, or sponsored by Libro.fm.

It can:

- sign a listener in and out
- read their library, with their place in each book and their bookmarks
- save their place, and mark books as finished
- get links to download their books, as M4B or MP3
- look up any book in the store, without an account

## Before you use it

- **It can stop working at any time.** It uses the private API of Libro.fm's own apps,
  which has no public documentation and can change without notice.
  [What is known about it](https://github.com/abraham/roam/blob/main/docs/libro-fm-api.md)
  was found by looking at its answers.
- **It isn't stable yet.** Until 1.0.0, a new minor version, such as 0.2.0, can have breaking
  changes. The [changelog](https://github.com/abraham/roam/blob/main/packages/librofm/CHANGELOG.md)
  says which.
- **Your app handles the listener's password.** This client signs in with the email and
  password of their account. Send the password only to `signIn`, never save it, and keep
  the access token in secure storage. Libro.fm gives tokens no expiry date, so revoke them
  when the listener signs out.
- **Don't log requests.** They contain the password or the token. Download links work for
  anyone who has them, so don't log those either.
- Check that what you make is allowed by Libro.fm's terms.

## Use

The client sends its requests with [dio](https://pub.dev/packages/dio), which your app
needs too:

```sh
dart pub add librofm dio
```

```dart
import 'package:dio/dio.dart';
import 'package:librofm/librofm.dart';

Future<void> printLibrary(String email, String password) async {
  // Says which app is asking, and how to reach you.
  const config = LibroFmConfig(userAgent: 'my_app (+https://example.com)');
  final dio = Dio();

  final auth = LibroFmAuth(dio, config: config);
  final token = await auth.signIn(email: email, password: password);

  final client = LibroFmClient(dio, accessToken: token, config: config);
  for (final book in await client.library()) {
    print('${book.title}: ${book.state?.position?.offset}');
  }
}
```

[example.dart](https://github.com/abraham/roam/blob/main/packages/librofm/example/example.dart)
is a whole program.

### Saving a place

Libro.fm ignores a change that is older than what it has. `syncPositions` returns the ISBNs
of the books that it did update:

```dart
final updated = await client.syncPositions([
  PositionUpdate(
    isbn: book.isbn,
    position: const ListeningPosition(
      trackIndex: 2,
      offset: Duration(minutes: 5),
    ),
    listenedAt: DateTime.now(),
    // Libro.fm saves this too, so send what it is now.
    isHidden: book.state?.isHidden ?? false,
  ),
]);
```

### Errors

Requests that fail throw a `LibroFmException`:

| Exception | Meaning |
|---|---|
| `LibroFmInvalidCredentialsException` | The email or password is wrong |
| `LibroFmUnauthorizedException` | The token doesn't work anymore, so sign in again |
| `LibroFmBlockedException` | Libro.fm doesn't accept this client, see below |
| `LibroFmNetworkException` | Libro.fm couldn't be reached |
| `LibroFmServerException` | Libro.fm answered with an error |
| `LibroFmFormatException` | The answer wasn't as expected, so the API may have changed |
| `LibroFmCancelledException` | The request was cancelled with its `CancelToken` |

Libro.fm only accepts sign-ins from clients that send a version of its own Android app. If
requests start to throw `LibroFmBlockedException`, set `LibroFmConfig.appVersion` to a
newer one.
