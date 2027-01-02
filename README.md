<img src="docs/logo.svg" width="96" alt="">

# Roam

An open-source, independent Android client for [Libro.fm](https://libro.fm),
made with Flutter. Roam (fka LibroAM) is not affiliated with, endorsed by, or sponsored by
Libro.fm.

The app can sign in, show and search your library, download books, and play them
offline. It has a sleep timer, speeds, chapters, and bookmarks, can archive books, and
shows the books of an author, narrator, series, genre, or publisher. With an account of
[Hardcover](https://hardcover.app), series and authors also have the books that you don't
have, with links to get them. It also shows your wishlist. Your progress is the same as in Libro.fm's own apps.
[docs/architecture.md](docs/architecture.md) describes how the code is organized.

| Library | Book | Player |
| :---: | :---: | :---: |
| <img src="docs/screenshots/library.webp" width="240" alt="The library, with books in progress above all books, and the player bar at the bottom"> | <img src="docs/screenshots/book.webp" width="240" alt="The page of a book, with buttons to resume it and to see its chapters"> | <img src="docs/screenshots/player.webp" width="240" alt="The player, with the cover, the chapter, the seek bar, and the controls"> |

The covers and the progress in these are examples.

## Packages

- [packages/librofm](packages/librofm): Dart client for Libro.fm, based on
  [what is known about its API](docs/libro-fm-api.md)
- [packages/hardcover](packages/hardcover): Dart client for the book catalog of
  [Hardcover](https://hardcover.app)
- [packages/roam](packages/roam): Flutter application, for Android only

## Development

Install the Flutter version in
[packages/roam/pubspec.yaml](packages/roam/pubspec.yaml) or newer. From the
root of the repository:

```sh
flutter pub get               # all packages share one pubspec.lock
dart format .
flutter analyze
(cd packages/hardcover && dart test)
(cd packages/librofm && dart test)
(cd packages/roam && flutter test)
(cd packages/roam && flutter run)   # needs a device with Android 14 or later
```

To try the app without an account, run it with a made-up Libro.fm. It installs as
`Roam fake`, next to the real one:

```sh
(cd packages/roam && flutter run -t tool/fake_main.dart)
```

In VS Code, `Roam fake (emulator)` under Run and Debug does the same, and starts the emulator
first. If yours isn't named `Pixel_10_Pro`, change `emulatorId` in
[launch.json](.vscode/launch.json) to one that `flutter emulators` lists.

An account of Hardcover can only be connected in builds that have the ID of the app
there. Releases do, and others need it as an option:

```sh
(cd packages/roam && flutter run \
  --dart-define=HARDCOVER_CLIENT_ID=$(gh variable get HARDCOVER_CLIENT_ID))
```

Add `--dart-define=HARDCOVER_EXPIRED=true` to try whether it stays connected after its
tokens expire.

To use the app on a phone like a release, connect it and run `tool/install.sh` in
`packages/roam`. That builds it with the ID for Hardcover, and updates the app that is there
without losing anything. An app from a [GitHub release](#releases) has another key, which
the script says how to use.

To measure how fast it is, connect a phone and run `tool/fling.sh` and
`tool/cold_start.sh` in `packages/roam`.

After changing a `uses:` line in a workflow, run
[`gh actions-lock`](https://github.com/github/gh-actions-lock).

## Releases

Raise both parts of `version` in
[packages/roam/pubspec.yaml](packages/roam/pubspec.yaml), such as from `0.1.0+1` to
`0.2.0+2`, and merge that into `main`. Then push a tag with the first part:

```sh
git switch main && git pull
git tag v0.2.0 && git push origin v0.2.0
```

[release.yml](.github/workflows/release.yml) builds the app, signs it, and publishes it as
`roam-v0.2.0.apk` in a GitHub release. A published release can't be changed, so fix
mistakes with another version.

### Signing key

This is needed once. Android only installs an update if it has the same key as the app
before, so **keep a copy of the file and its password somewhere safe**. Without them,
everyone has to uninstall the app to get the next version.

```sh
keytool -genkeypair -keystore ~/libroam.keystore -alias libroam \
  -keyalg RSA -keysize 4096 -validity 10000 -dname "CN=LibroAM"
```

The names are from before the app was renamed. The build looks for that alias.

Only workflows for tags that start with `v` get the key:

```sh
gh api -X PUT repos/abraham/roam/environments/release \
  -F 'deployment_branch_policy[protected_branches]=false' \
  -F 'deployment_branch_policy[custom_branch_policies]=true'
gh api repos/abraham/roam/environments/release/deployment-branch-policies \
  -f name='v*' -f type=tag
base64 -i ~/libroam.keystore | gh secret set ANDROID_KEYSTORE_BASE64 --env release
gh secret set ANDROID_KEYSTORE_PASSWORD --env release   # asks for it
```

### Packages

To publish [hardcover](https://pub.dev/packages/hardcover) or
[librofm](https://pub.dev/packages/librofm) on pub.dev, raise its `version`, add that to its
changelog, and merge that into `main`. Then push a tag such as `librofm-v0.1.0`.
