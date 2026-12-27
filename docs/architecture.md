# Architecture

Where code goes and what it may use. [PLAN.md](../PLAN.md#architecture) has the
reasoning, targets, and limits. Record rules, limits, and measurements here as
they are implemented.

## Packages

| Package | Owns | Must not use |
|---|---|---|
| `librofm` | Libro.fm authentication, requests, models, pagination, and errors | Flutter, app storage |
| `libroam` | Everything else: UI, state, playback, persistence, downloads, and Android | |

`libroam` depends on `librofm` through the Dart workspace, never the other way
around.

`librofm` gets its `Dio` from the engine, and waits at most 30 seconds at a time where
that sets no timeouts. Its exceptions separate a rejected login from every other
failure, for the signed-out banner. Its models compare by value, so the engine can tell
which books changed. See [libro-fm-api.md](libro-fm-api.md) for what it relies on.

## Layout of `libroam`

```text
packages/libroam/lib/
  main.dart
  start.dart           # connects the engine, Android, and the stores
  engine_client.dart   # starts the engine and carries messages
  model/               # commands, events, and view objects
  engine/              # runs in its own isolate, one folder per domain
    run_engine.dart    # entry point of the isolate
    engine.dart        # passes each command to its domain
    accounts/  artwork/  database/  downloads/  library/  progress/  sync/
  frame_recorder.dart  # logs how fast the app is, for the scripts in tool/
  jobs/                # asks Android for time to download and refresh
  playback/            # controls the audio player
  ui/
    stores/            # what is shown, as ValueListenables
```

Folders without code hold a `.gitkeep`. Delete it when adding the first file.

## Messages

- [start.dart](../packages/libroam/lib/start.dart) starts the engine before Flutter's
  binding. Commands sent before it is ready
  wait in [engine_client.dart](../packages/libroam/lib/engine_client.dart).
- Commands and events are sealed classes in
  [messages.dart](../packages/libroam/lib/model/messages.dart), so the analyzer finds
  every place that has to handle a new one.
- `OpenLibrary` has a number that goes up with each request, and its answer repeats
  it. [LibraryStore](../packages/libroam/lib/ui/stores/library_store.dart) ignores
  answers to earlier ones. Do the same for everything else that can be asked twice.
- An error that nothing expected is logged without its message, which could be
  private, and the engine continues. If the engine can't start, or stops, there is one
  `EngineFailed`. The library then shows an error with a button that starts a new
  engine and asks for everything again.

## Android

The Kotlin code is in
[android/app/src/main/kotlin](../packages/libroam/android/app/src/main/kotlin/dev/abraham/libroam).

- **One Flutter engine per process.** `DartRuntime` has it, and the activity, playback,
  and download jobs all use that one. So there is one engine isolate, and nothing else
  ever writes to the database. It also means that Dart keeps saving the position after
  the screen is closed. Never create another `FlutterEngine`.
- **Dart runs without a screen.** A job can start the process, which runs `main` as
  usual. Don't assume in Dart that someone is looking.
- Android can't send messages to background isolates, so the UI isolate passes them
  on: [AppStore](../packages/libroam/lib/ui/stores/app_store.dart) connects the engine
  to [Player](../packages/libroam/lib/playback/player.dart) and
  [DownloadJobs](../packages/libroam/lib/jobs/download_jobs.dart). Each has a channel
  in Kotlin. Dart calls `attach` first, so nothing is sent before it listens.
- Backups are off, since they would have the login.

### Refreshing

`RefreshWorker` asks Dart to refresh the library, and starts it if it isn't running.
WorkManager runs it every 12 hours while there is a login. After a refresh that failed
for a reason that can go away, another one tries again as soon as there is a network,
and waits longer each time. The app also refreshes when it starts, and when it is opened
again after more than 15 minutes.

### Playback

`PlaybackService` is a Media3 session service with ExoPlayer. It handles audio focus,
unplugged headphones, the notification, and headsets. Previous and next are removed,
because with one file per book they would jump to its start.

The player says where it is on every change, and every 5 seconds while playing. The UI
works out the time in between.

### Downloads

- `DownloadJob` is a user-initiated data transfer job. It only provides time and a
  notification. The engine downloads, one book at a time, until the queue is empty.
- The queue is in the database. If the connection is lost or Android stops the job, the
  book stays queued, and Android starts the job again later. Without a login, it
  continues after signing in. After any other problem, the listener has to try again.
- A partial file has the extension `.part`. It continues only if the server confirms
  with its `ETag` or `Last-Modified` that the file is the same.
- The access token isn't sent to the servers that have the files and covers.
- Without a login, downloads stop and keep what they have. They continue after signing
  in.

## Data

- [database.dart](../packages/libroam/lib/engine/database/database.dart) has the schema
  as a list of migrations. Only add to it. If the database can't be opened, the app says
  so and leaves the file alone.
- The token is in Android's secure storage, and never in the database.
- The account stays when its login is rejected, and only that account can sign in
  again. Books that are removed from the library stay in the database, and are shown
  while they are downloaded.
- Signing out only deletes the token, and tells Libro.fm if it can be reached. Removing
  the account deletes every table's rows, the audio, and the covers.
- What Libro.fm says replaces the library in one transaction. The table `refreshes`
  has when that last worked, and how it last failed.
- Positions are stored as Libro.fm does: a track, counted from zero, and the time since
  its start. [TrackTimeline](../packages/libroam/lib/engine/progress/track_timeline.dart)
  converts them to time in the file. That time is stored too, since the tracks are gone
  once a download is removed.

### Covers

[Artwork](../packages/libroam/lib/engine/artwork/artwork.dart) downloads them, 8 at a
time with up to 60 waiting.

- They are a cache of 200 MB. The ones that were shown the longest ago are deleted
  first, and Android can delete any of them.
- The cover of a downloaded book is moved to the folder of the books, doesn't count,
  and stays until the download is removed.
- Each has a dark color, found in another isolate since decoding is slow. It is the
  placeholder, and the background of the book's page.
- Rows ask for a cover when they are built.
  [CoverStore](../packages/libroam/lib/ui/stores/cover_store.dart) sends all requests of
  a frame at once.

## UI

- Stores have a `ValueListenable` for each thing that changes on its own.
  [AppStore](../packages/libroam/lib/ui/stores/app_store.dart) passes them the events.
- What is loaded is a [RemoteData](../packages/libroam/lib/model/remote_data.dart).
- The library is the home page, and other pages open on top of it. There is no
  navigation bar, which leaves the bottom of the screen for the player.
- The design is in [theme.dart](../packages/libroam/lib/ui/theme.dart). It is always
  dark and nearly neutral, so covers have the strongest colors. There is one accent
  color, for what can be done. The background is also in `res/values/colors.xml`, so the
  window doesn't flash while the app starts.
- Controls are Material 3 Expressive wherever Flutter has it. Set that in the theme, not
  for single buttons.
- Everything that is only shown by color, a line, or a gesture is also there as text or
  a button, such as "Update library" in the settings for pulling down.
- Covers move between pages, unless animations are turned off in Android.
- [app_test.dart](../packages/libroam/test/ui/app_test.dart) checks every page for
  contrast, labels, touch targets, and large text on a small screen. Add new pages
  there.

## Import rules

[layers_test.dart](../packages/libroam/test/layers_test.dart) checks these:

- `ui/` does not import the engine, or packages for requests or storage. Add new
  packages of that kind to the list in the test.
- `model/` does no I/O and does not import other layers.
- `engine/` does not import `ui/`, `jobs/`, or `playback/`.
- Outside of `engine/`, only `engine_client.dart` imports it, and only
  `run_engine.dart`.
- Only `engine/` uses `librofm`.
- The entry file of an engine domain has the name of its folder, such as
  `engine/library/library.dart`. Everything else in the folder is private to it.

Imports within `libroam` are written as `package:libroam/…`, which the analyzer
enforces, so that the test recognizes them.

## Measurements

**Nothing has been measured on a phone yet.** Both scripts install an app of their own
with 1,000 made-up books, so the real one is left alone:

- `tool/fling.sh` prints frame times while flinging, and how long pages take to open.
  With `--busy`, it downloads and plays at the same time.
- `tool/cold_start.sh` prints how long the stored library takes to appear.

They were only tried on an emulator, which says nothing about a phone. The filter
target can't be measured before there are filters.

What was tried on an emulator with Android API 37, with generated audio unless noted:

- Killing the app while downloading, and starting the job again without a screen: it
  continued with the partial file. Opening the app then used the same engine.
- Playing in airplane mode with the screen off, and after swiping the app away.
- Resuming at the saved position after a force-stop and a restart of the device.
- Playing a real M4B file made with `afconvert`.
- Refreshing from WorkManager while the app wasn't running.
- Removing a download, and removing the account, which left no files or rows.

On a phone, a real book from Libro.fm was downloaded and played, and kept its position.

Positions are only right in Libro.fm's own apps if the track lengths of a book add up to
its M4B file. The first time a book plays after the app starts, `adb logcat -s flutter`
shows both as `TIMELINE`. So far, one book was compared: its file is 10:31:16.557, and
its tracks are 0.171 seconds shorter.
