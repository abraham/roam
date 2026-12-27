<img src="docs/logo.svg" width="96" alt="">

# LibroAM

An open-source, independent Android client for [Libro.fm](https://libro.fm),
made with Flutter. LibroAM is not affiliated with, endorsed by, or sponsored by
Libro.fm.

The app can sign in, show and search your library, download books, and play them
offline. It has a sleep timer, speeds, chapters, and bookmarks, can archive books, and
shows the books of an author, narrator, series, genre, or publisher. Your progress is the
same as in Libro.fm's own apps. [PLAN.md](PLAN.md) describes what is planned, and
[docs/architecture.md](docs/architecture.md) how the code is organized.

## Packages

- [packages/librofm](packages/librofm): Dart client for Libro.fm, based on
  [what is known about its API](docs/libro-fm-api.md)
- [packages/libroam](packages/libroam): Flutter application, for Android only

## Development

Install the Flutter version in
[packages/libroam/pubspec.yaml](packages/libroam/pubspec.yaml) or newer. From the
root of the repository:

```sh
flutter pub get               # both packages share one pubspec.lock
dart format .
flutter analyze
(cd packages/librofm && dart test)
(cd packages/libroam && flutter test)
(cd packages/libroam && flutter run)   # needs a device with Android 14 or later
```

To try the app without an account, run it with a made-up Libro.fm. It installs as
`LibroAM fake`, next to the real one:

```sh
(cd packages/libroam && flutter run -t tool/fake_main.dart)
```

To measure how fast it is, connect a phone and run `tool/fling.sh` and
`tool/cold_start.sh` in `packages/libroam`.

After changing a `uses:` line in a workflow, run
[`gh actions-lock`](https://github.com/github/gh-actions-lock).
