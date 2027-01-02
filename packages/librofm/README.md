# librofm

An unofficial Dart client for [Libro.fm](https://libro.fm). It is not affiliated with,
endorsed by, or sponsored by Libro.fm.

It can:

- sign a listener in and out
- read their library, with their place in each book and their bookmarks
- read their wishlist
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
  the access token in secure storage. Libro.fm gives tokens no expiry date, so call
  `signOut` when one isn't needed anymore.
- **Don't log requests.** They contain the password or the token. Download links work for
  anyone who has them, so don't log those either.
- **Web apps need a proxy.** Libro.fm refuses requests from other sites, see
  [below](#web).
- Check that what you make is allowed by Libro.fm's terms.

## Use

```sh
dart pub add librofm
```

It sends its requests with the `Dio` that you give it. To set that up, such as for a proxy,
add [dio](https://pub.dev/packages/dio) too.

```dart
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

### Places in a book

Libro.fm stores a place as a track and the time since its start, also for an M4B, which is
one long file. The manifest of a download converts between the two:

```dart
final manifest = await client.m4bManifest(book.isbn);
final position = book.state?.position;
if (manifest != null && position != null) {
  final time = manifest.timeOf(position);
  print('Continue at $time');
}
```

`manifest.positionAt(time)` is the opposite, for saving where the player is. Both are null
when the place can't be known, such as after Libro.fm replaced the audio. Don't start over
and save that then, or the listener loses their place.

### Saving a place

`BookUpdate.of` changes only what you give it: the position, or whether the book is finished
or archived. Libro.fm saves the others along with it, so read them right before. An old
state would undo what the listener did on another device since.

```dart
final state = await client.bookState(book.isbn);
final result = await client.updateBooks([
  BookUpdate.of(
    book,
    state: state,
    at: DateTime.now(),
    position: const ListeningPosition(
      trackIndex: 2,
      offset: Duration(minutes: 5),
    ),
  ),
]);
```

To mark it as finished instead, give it `isFinished: true`, and to archive it,
`isArchived: true`.

Libro.fm ignores a change that is older than what it has. The result has the ISBNs of the
books that it `updated`, and of those that it `ignored`.

### Web

Browsers can't send requests to Libro.fm from another site. Send them to a proxy of your own
instead:

```dart
const config = LibroFmConfig(
  userAgent: 'my_app (+https://example.com)',
  baseUrl: 'https://example.com/libro',
);
```

`https://example.com/libro/oauth/token` then has to answer with what
`https://libro.fm/oauth/token` does, and so on. The proxy has to:

- pass on the method, the body, the status, and the headers `Authorization`, `Content-Type`,
  and `X-LibroFm-AppVer`
- set `User-Agent` to that of your app, since browsers send their own
- only send requests to `libro.fm`, and not log them, since it gets passwords and tokens
- if it is on another site than your app, allow that site and those headers with
  [CORS](https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/CORS), and expose `Server`,
  `WWW-Authenticate`, and `Retry-After`

Covers and downloads have links to other servers, which don't go through the proxy.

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
