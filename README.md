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

## Releases

Raise both parts of `version` in
[packages/libroam/pubspec.yaml](packages/libroam/pubspec.yaml), such as from `0.1.0+1` to
`0.2.0+2`, and merge that into `main`. Then push a tag with the first part:

```sh
git switch main && git pull
git tag v0.2.0 && git push origin v0.2.0
```

[release.yml](.github/workflows/release.yml) builds the app, signs it, and publishes it as
`libroam-v0.2.0.apk` in a GitHub release. A published release can't be changed, so fix
mistakes with another version.

### Signing key

This is needed once. Android only installs an update if it has the same key as the app
before, so **keep a copy of the file and its password somewhere safe**. Without them,
everyone has to uninstall the app to get the next version.

```sh
keytool -genkeypair -keystore ~/libroam.keystore -alias libroam \
  -keyalg RSA -keysize 4096 -validity 10000 -dname "CN=LibroAM"
```

Only workflows for tags that start with `v` get the key:

```sh
gh api -X PUT repos/abraham/libroam/environments/release \
  -F 'deployment_branch_policy[protected_branches]=false' \
  -F 'deployment_branch_policy[custom_branch_policies]=true'
gh api repos/abraham/libroam/environments/release/deployment-branch-policies \
  -f name='v*' -f type=tag
base64 -i ~/libroam.keystore | gh secret set ANDROID_KEYSTORE_BASE64 --env release
gh secret set ANDROID_KEYSTORE_PASSWORD --env release   # asks for it
```
