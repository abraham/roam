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
  main.dart            # connects the engine client to the stores
  engine_client.dart   # starts the engine and carries messages
  model/               # commands, events, and view objects
  engine/              # runs in its own isolate, one folder per domain
    run_engine.dart    # entry point of the isolate
    engine.dart        # passes each command to its domain
    accounts/  artwork/  database/  downloads/  library/  progress/  sync/
  playback/            # audio player and device media controls
  ui/
    stores/            # what is shown, as ValueListenables
```

Folders without code hold a `.gitkeep`. Delete it when adding the first file.

## Messages

- `main` starts the engine before Flutter's binding. Commands sent before it is ready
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

## UI

- Stores have a `ValueListenable` for each thing that changes on its own.
  [AppStore](../packages/libroam/lib/ui/stores/app_store.dart) passes them the events.
- What is loaded is a [RemoteData](../packages/libroam/lib/model/remote_data.dart).
- The library is the home page, and other pages open on top of it. There is no
  navigation bar, which leaves the bottom of the screen for the player.
- The theme is always dark. Its background is also in `res/values/colors.xml`, so the
  window doesn't flash while the app starts.
- [app_test.dart](../packages/libroam/test/ui/app_test.dart) checks every page for
  contrast, labels, touch targets, and large text on a small screen. Add new pages
  there.

## Import rules

[layers_test.dart](../packages/libroam/test/layers_test.dart) checks these:

- `ui/` does not import the engine, or packages for requests or storage. Add new
  packages of that kind to the list in the test.
- `model/` does no I/O and does not import other layers.
- `engine/` does not import `ui/`.
- Outside of `engine/`, only `engine_client.dart` imports it, and only
  `run_engine.dart`.
- Only `engine/` uses `librofm`.
- The entry file of an engine domain has the name of its folder, such as
  `engine/library/library.dart`. Everything else in the folder is private to it.

Imports within `libroam` are written as `package:libroam/…`, which the analyzer
enforces, so that the test recognizes them.

## Measurements

Nothing has been measured yet.
