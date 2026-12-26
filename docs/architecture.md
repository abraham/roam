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

## Layout of `libroam`

```text
packages/libroam/lib/
  main.dart            # not written yet
  engine_client.dart   # not written yet; starts the engine and carries messages
  model/               # commands, events, and view objects
  engine/              # runs in its own isolate, one folder per domain
    accounts/  artwork/  database/  downloads/  library/  progress/  sync/
  playback/            # audio player and device media controls
  ui/
    stores/            # what is shown, as ValueListenables
```

Folders without code hold a `.gitkeep`. Delete it when adding the first file.

## Import rules

[layers_test.dart](../packages/libroam/test/layers_test.dart) checks these:

- `ui/` does not import the engine, or packages for requests or storage. Add new
  packages of that kind to the list in the test.
- `model/` does no I/O and does not import other layers.
- `engine/` does not import `ui/`.
- Only `engine/` uses `librofm`.
- The entry file of an engine domain has the name of its folder, such as
  `engine/library/library.dart`. Everything else in the folder is private to it.

Imports within `libroam` are written as `package:libroam/…`, which the analyzer
enforces, so that the test recognizes them.

## Measurements

Nothing has been measured yet.
