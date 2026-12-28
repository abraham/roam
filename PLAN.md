# Roam plan

## Vision

Build Roam, an open-source, independent Android client for Libro.fm made with
Flutter, as a dark, immersive, minimalist audiobook workspace. Roam is not
affiliated with, endorsed by, or sponsored by Libro.fm. The main screen is a
library of books, with clear actions to download and play them. Use modern
Material expressive patterns for motion, shape, and feedback without distracting
from book artwork or content. Support accessible contrast, text scaling, screen
readers, reduced motion, and keyboard navigation.

Android is the only planned platform. Scaffold only the Android target, and use
Android APIs directly where they serve the app better than a cross-platform
abstraction. Android Auto and the PDF extras included with some books are out of
scope.

Support only Android versions that still receive security patches in the
[Android Security Bulletins](https://source.android.com/docs/security/bulletin).
As of December 2026 that is Android 14 and later, so start with `minSdk` 34.
Check the bulletins before each release and raise the minimum when a version is
dropped. Listeners on a dropped version keep their last compatible release.

## Workspace

Use a Dart workspace with a shared, compatible Dart SDK:

```text
packages/
  hardcover/   # Dart client for the catalog of Hardcover, for V2
  librofm/     # Dart client for Libro.fm
  roam/        # Flutter application (Android only)
```

- **librofm** owns service authentication and API requests, response models,
  pagination, error mapping, and contract tests. Keep Flutter and app storage
  dependencies out of this package. Inject the HTTP transport and configuration
  so the client can be tested independently.
- **roam** owns presentation, application state, playback, persistence,
  downloads, and Android integrations. Depend on `librofm` through the
  workspace. [Architecture](#architecture) describes how it is organized.

First establish which Libro.fm integrations, authentication flows, metadata,
download and playback capabilities, and usage terms are actually available.
Do not assume undocumented endpoints or circumvent service protections. Design
capabilities and graceful fallbacks around what can be supported. Obtain
chapter data only from authorized sources.

## Architecture

Modeled on the architecture of Lightning, a fediverse reader built the same way.
The goal is that scrolling stays smooth and everything opens right away.

1. **One isolate draws, another does everything else.** Drawing has about 8 ms per
   frame, and nothing else may use it up.
2. **Everything arrives ready to draw.** The engine works out ahead of time
   whatever it can, once.
3. **What is already there shows first.** Libro.fm is asked afterwards.
4. **A change rebuilds what changed.** Progress on one book rebuilds one row, not
   the library.
5. **Everything has a limit.** Downloads, artwork, and memory are all bounded.

### Two isolates

```text
UI isolate                               Engine isolate
──────────                               ──────────────
builds, lays out, and paints  commands   Libro.fm requests and JSON
keeps what is shown          ─────────▶  SQL, files, artwork, and tokens
relays to the audio player     events    search, filters, sorting, and series
                             ◀─────────  sync and the download queue
```

- The UI isolate draws, keeps what is shown, and sends commands. It never makes
  requests, decodes JSON, uses the database, or sorts and filters books.
- Start one long-lived engine before Flutter's binding, rather than an isolate per
  task. Commands sent before it is ready wait in an `EngineClient`. If the engine
  stops, show an error with a way to restart it.
- Messages are typed, immutable, and few. Send flat `BookView` objects with display
  text, sizes, and colors already worked out. `librofm` models never leave the
  engine. After the first load, send only the books that changed.
- Number each view and refresh, and ignore events for an earlier one, so a slow
  answer cannot replace what the listener went on to.

### Layout

```text
packages/roam/lib/
  main.dart
  engine_client.dart   # starts the engine and carries messages
  model/               # commands, events, and view objects; no I/O
  engine/              # one folder per domain, each with one entry file
    accounts/  artwork/  database/  downloads/  library/  progress/  sync/
  playback/            # audio player and device media controls
  ui/
    stores/            # what is shown, as ValueListenables
```

- Keep repositories for the Libro.fm client, SQL, and file storage inside the
  engine, and the device media controls repository in `playback/`. Pass them in so
  tests can replace them.
- Split UI state into small stores of `ValueListenable`s, with no state management
  package. Each book has its own listenable. The playback position has one that only
  the player listens to, so a moving position never rebuilds the library.
- Model anything loaded asynchronously as `RemoteData`, with separate initial,
  pending, success, and failure states.
- Use the packages Lightning already relies on: `dio` for requests, `sqlite3` for
  the database, and `flutter_secure_storage` for tokens.

### Where Roam differs from Lightning

- **SQL is the source of truth.** Lightning's cache is optional and can be thrown
  away. Roam's database holds progress and bookmarks that may exist nowhere
  else, so it needs a relational schema, tested migrations, and a visible error if
  it cannot be opened or written. Never recover by deleting it.
- **Playback cannot run in the engine.** Background isolates [cannot receive
  unsolicited messages](https://docs.flutter.dev/perf/isolates) from Android,
  which audio plugins use for player events. So a small Kotlin service on Media3
  plays, and a thin adapter on the UI isolate relays commands and events. Playback
  outlives the screen, and the engine saves the position it is sent every few seconds
  and on pause, seek, and track change.
- **Work continues without a screen.** Sync and download jobs can start the process
  with no UI. Only one engine may write at a time, so the process has a single Flutter
  engine that the screen, playback, and jobs share. Whichever needs it first starts it,
  and it stays until the process ends.
- **Audiobook files are large.** Stream them to disk without passing the bytes
  through the UI isolate. Work that would hold up the engine for long, such as
  extracting zip files, runs in a separate worker.
- **Libraries are small.** Lightning's scheme for forgetting posts and its
  mid-list anchoring are not needed. Add them only if measurements call for it.

### Starting

1. `MainActivity` passes saved settings to `main`, so the first frame has the right
   theme.
2. The engine opens the database and sends the library, without waiting for tokens.
3. Tokens are decrypted, and Libro.fm is asked for changes.
4. Interrupted downloads resume, and artwork over the limit is cleaned up, except for
   downloaded books.

### Lists and artwork

- Build only the visible rows and a few beyond. Reuse the row widget when its book
  has not changed, and do not animate rows while scrolling.
- Reserve space for covers so nothing moves when they arrive. Show a color from the
  artwork as the placeholder, worked out by the engine once a cover is downloaded.
- The engine downloads covers to files and sends their paths. Flutter decodes them
  at the size they are shown.

### Targets

Measure on a Pixel 11 Pro XL at 120 Hz with a generated library of 1,000 books, in
profile mode, or release mode for cold starts. Also check an older mid-range phone. The scripts
are in `packages/roam/tool/`, and
[architecture.md](docs/architecture.md#measurements) has what was measured.

| Measure | Target |
|---|---|
| Cold start to the stored library | under 500 ms |
| Filter tap to its results | under 50 ms |
| Book tap to its details, and back | under 50 ms |
| Play tap to sound, for a downloaded book | under 300 ms |
| UI and raster time per frame while flinging, p99 | under 8 ms each |
| Longest time to apply an event | under 1 ms |
| Frames over 16 ms in 30 seconds of flinging | 0 |
| Listening position lost if the app is killed | under 10 seconds |

Repeat the fling with a download and playback running.

### Limits

Starting values, to be adjusted by measuring:

| What | Limit |
|---|---|
| Audiobook downloads at once | 1, with the rest queued |
| Artwork downloads at once, and waiting | 8 and 60 |
| Artwork on disk, for books that are not downloaded | 200 MB, least recently used removed first |
| Decoded images | Flutter's own limit |

Audiobook downloads have no size limit, but check free space first. Only the
listener removes them. Artwork for a downloaded book is part of its download: fetch
it with the audio, keep it for as long as the download, and do not count it toward
the artwork limit. Removing the download makes its artwork ordinary cached artwork
again.

### What keeps it this way

- A `layers_test.dart` fails if the UI imports a package for requests or storage, if
  `librofm` is used outside the engine, or if the engine imports the UI. It also
  checks that engine domains use each other only through their entry files.
- `tool/fling.sh` and `tool/cold_start.sh` measure on a real phone. Emulators say
  nothing about frame times. Run the fling before and after changing a row.
- `docs/architecture.md` records the rules, limits, and latest measurements,
  including what has not been measured.

## Library and discovery

- Show cached owned books immediately, with artwork, listening progress,
  download state, and a resume action. Provide search and filters for downloaded,
  in-progress, and finished books.
- Let listeners archive books, as in Libro.fm's own apps, and bring them back. Keep
  archived books out of the library, but let a filter and search find them.
- Offer book details, download/remove-download controls, and playback controls.
  Removing a download must not remove the book from the library or its progress.
- Show available chapters with titles and ordering, and let listeners navigate
  between chapters from book details and playback controls. About half of the books
  have no chapter titles, so number their tracks instead, and design for that as a
  common case.
- Provide author and series views with links from each book. In v1 these cover
  owned books only: a Mistborn page orders the owned entries by series number and
  makes unstarted, in-progress, and finished books easy to scan. Libro.fm appears
  to supply only author names, a series name, and a series number, so group by
  normalized name under local IDs that V2 can link to an external source. Handle
  missing or ambiguous metadata without inventing entries, and do not imply that
  a series is complete.
- Show the narrators, genres, and publisher of a book too. Each leads to the owned books
  that have the same.
- Indicate stale data, offline status, pending work, and recoverable errors
  without blocking access to cached books.

## Signed-out behavior

When a login expires or the listener signs out, the app keeps working with the
state it has. Sign-in is required only when no account is on the device: on first
launch or after removing the account.

- Show a banner on the library page saying the listener is signed out and that
  sync is paused, with a **Sign back in** action. Do not use blocking dialogs,
  redirect to a login screen, or interrupt playback.
- Keep the library, downloads, progress, bookmarks, and settings. Browsing and
  playing downloaded books work as usual, and removing downloads stays available.
- Pause sync and new downloads. Keep partly completed downloads, and explain that
  signing in is needed when the listener tries to download a book.
- Keep recording progress locally and queue it. After the listener signs back in,
  sync the queue as usual, resume paused downloads, and
  dismiss the banner.
- Store the access token, never the password. On sign-out, delete the token and
  revoke it if the service supports that.
- Show the banner only when the service rejects the login. Treat network errors,
  outages, and other rejections as sync errors, so the app does not ask for a
  sign-in that would not help.
- Allow one account at a time. Signing out keeps the account on the device, and
  only that account can sign back in. Reject any other account without changing
  local data, and explain that the current account must be removed first.
- Offer **Remove account** as a separate, confirmed action, available whether or
  not the listener is signed in. It deletes the token, library data, progress,
  bookmarks, and downloads from the device, then returns to first-launch sign-in.
  Before confirming, warn about bookmarks and progress that have not synced and
  would be lost.
- Store a stable account identifier with the local data and check it before saving
  a new token or syncing. Use the service's account ID if available, otherwise the
  normalized sign-in email.

## Offline-first data and playback

- Persist library metadata, chapters, authors, series, relationships, progress,
  and sync state in SQL. Store downloaded audio and artwork in file storage; SQL
  stores their metadata and locations. Encrypt credentials with a key held in
  Android Keystore; keep them out of logs, the database, and device backups.
- Treat local storage as the source of truth. The engine reads it and sends the UI
  what to show. Sync in the background with WorkManager, and refresh on launch,
  resume, or user request.
  Reconcile additions, changes, and removals transactionally without losing
  local downloads or unsynced progress. Record sync failures and retry with
  backoff; use incremental sync only if the service supports it.
- Save playback position locally during playback and on pause, interruption, or
  shutdown.
- Sync progress the way the Libro.fm API supports it, and no further. Use its
  position format, finished state, timestamps, and conflict rule, so Roam behaves
  like Libro.fm's own apps. Do not add a separate conflict system or prompts.
  - The API stores a track index, seconds, timestamps, and a finished state for each
    book, and keeps the latest change. See
    [docs/libro-fm-api.md](docs/libro-fm-api.md#save-positions).
  - A stored track can be beyond the last one, when Libro.fm replaced the audio.
    Keep the position, and let the listener choose where to continue.
  - Queue only the latest position for each book. Send the time the listening
    happened, not the time of the upload, so that older offline progress does not
    look new.
  - If the API does not support progress sync, keep progress on the device.
- Track the playback chapter alongside audio position and restore both when
  playback resumes.
- Manage downloads as persistent, cancellable jobs with progress, retry, and
  storage-space errors. Write to temporary files and atomically promote completed
  downloads; clean up incomplete files safely and recover jobs after restart.
  Run them as user-initiated data transfer jobs and show progress in a
  notification.
- Download a whole book in one job, and request its links only when the job starts,
  not when it is queued. Expired links should then be rare, mostly after a long
  pause or lost connection. When one expires, request a new link and continue from
  the partial file if the server supports it and the file has not changed;
  otherwise restart that file. The listener should not notice. If a new link also
  fails, stop and show a download error with a retry action.
- Play audio from a `mediaPlayback` foreground service with a media session, and
  use a device media controls repository for play, pause, seek, chapter
  navigation, and notification, lock-screen, and headset controls. Handle audio
  focus and pause when headphones disconnect. Offline playback uses complete
  local files; unavailable content should fail gracefully.

## Listening controls

Add these later in v1, once basic offline playback is reliable. All of them work
offline.

- **Playback speed:** offer 0.5x to 3x in small steps with pitch preserved.
  Remember the speed per book, with a default for new books, and show time
  remaining at the current speed. Store positions in audio time, so changing speed
  never moves them.
- **Sleep timer:** offer preset and custom durations and end of chapter. Fade out
  before pausing, allow extending or cancelling from the player, and keep the
  timer running in the playback service while the screen is off. Save where the
  timer stopped so the listener can return to it. Without chapter metadata, hide
  the end-of-chapter option.
- **Skip intervals:** let the listener set back and forward intervals separately,
  defaulting to 15 seconds back and 30 forward. Use them in the player,
  notification, lock screen, and headset controls, and skip correctly across
  track boundaries.
- **Bookmarks:** save the current position with an optional note; list bookmarks
  by book with chapter and time; and jump to, edit, or delete them. Store them in
  SQL and keep them when a download is removed. Libro.fm returns the bookmarks of
  its own apps, so import those. Keep new ones local until it is known how to save
  them there.

## Delivery

1. **Validate feasibility:** document service permissions, supported operations,
   progress sync behavior, and metadata sources; confirm that audio, download, and
   background-work plugins support the Android APIs this plan relies on.
2. **Foundation:** scaffold the workspace and packages; establish formatting,
   analysis, CI, the engine isolate and its messages, layer tests, a basic dark
   theme, and accessible navigation. Start `docs/architecture.md`.
3. **Thin slice:** prove the riskiest path end to end with a plain interface: sign
   in, list books, download one, play it offline, and resume after a restart.
   - Include only what this path needs: authentication and library retrieval in
     `librofm`, a small SQL schema, one download job, and the playback service.
   - Download M4B files. Each is one file, so there is nothing to extract, and
     downloads are simple to continue. If some books turn out to have none, add MP3
     zips. Positions convert between file time and the service's tracks by
     adding up track lengths. For the first real book, these add up to the M4B within
     0.2 seconds over 10.5 hours.
   - Show that a background job and an open app never write to the database at the
     same time.
   - Write production code with tests, not a throwaway prototype, so later steps
     extend it.
   - Done when a real book downloads, plays in airplane mode with the screen off,
     and resumes at the saved position after the app is force-stopped and the
     phone is restarted. Resolve any failure here before starting step 4.
4. **Library and sync:** complete the cached library, background reconciliation,
   signed-out behavior, and the full dark design system. Add the measuring tools
   and record the first results.
5. **Listening:** add chapter metadata and navigation, download recovery and
   management, progress sync where supported, and the remaining device media
   controls.
6. **Listening controls:** add playback speed, sleep timer, configurable skip
   intervals, and bookmarks.
7. **Discovery and polish:** add author and series navigation for owned books,
   search and filters, accessibility refinements, and performance profiling.

Complete series and author data, transcripts, and read-along are deferred to
[V2](#v2).

## Verification

Add unit and contract tests for the client and repositories with fake service
responses, storage, and media controls. Cover pagination, failures, migrations,
sync conflicts, missing metadata, download recovery, and expired download links.
Add widget tests for library, book, chapter, author, and series states,
including offline and accessibility behavior. Exercise sign-in, sync, download,
restart, offline playback, chapter navigation, progress, and interruptions in
integration tests on the oldest and newest supported Android versions. Cover the
sleep timer with the screen off, skips across track boundaries, saved positions
after speed changes, and bookmarks after a download is removed. Cover a login
that expires during playback, sync, and a download; progress recorded while
signed out; signing back in; rejecting a different account; and removing an
account. Cover the engine stopping and restarting, late answers being ignored,
and a background job starting while the app is open. Run Dart/Flutter
formatting, analysis, and targeted tests in CI; profile frame timing separately
on representative hardware.

## V2

Start after v1 ships. V2 has two independent tracks that can ship in either
order: complete series and author data from a second source, and transcripts with
read-along. V1 needs no tables, UI, or dependencies for either.

### Series and author metadata

Add a second data source so series pages can show unowned books and use stable
series, book, and author IDs.

- Start with [Hardcover](https://docs.hardcover.app/api/getting-started/), whose
  documented GraphQL API covers series, their books, and authors. It is in beta
  and may change, so evaluate [Open Library](https://openlibrary.org/developers/api)
  as an alternative.
- Put sources behind a `BookMetadataRepository`, with each API client in its own
  Dart package like `librofm`. Libro.fm remains the authority on ownership, and
  local progress on listening state; the second source only adds catalog data.
- Make it optional. Hardcover requires each listener to connect their own account
  through OAuth, so request read-only catalog access, keep tokens in secure
  storage, and never ship a shared token. Explain that lookups send book
  identifiers to the service. Without a connection, keep the v1 owned-only pages.
- Match owned books by ISBN first, then by title and author. Compare at the book
  level rather than by ISBN, because one book has many editions and an owned
  audiobook must not also appear as unowned. Let the listener confirm or correct
  uncertain matches, and preserve those corrections across refreshes.
- Show the full series in order, marking each book as unowned, unstarted, in
  progress, or finished. Separate main entries from novellas and companions,
  support fractional numbers and books in several series, and distinguish
  unreleased books. Link unowned books to Libro.fm where a listing can be found.
- Cache results in SQL with their source, external IDs, and fetch time, so pages
  work offline. Fetch on demand, refresh occasionally, respect rate limits, and
  credit the source. Disconnecting removes its tokens and cached data.

### Transcription

Generate transcripts from downloaded audio with on-device speech-to-text, so the
feature works offline and does not depend on Libro.fm supplying text.

- Transcribe only fully downloaded books, and only when the listener asks. Keep
  audio and transcripts on the device: no uploads, sharing, or export. Confirm in
  the feasibility review that generating transcripts for personal use is
  permitted.
- Put the engine behind a `TranscriptionRepository` that takes an audio range and
  returns text segments with start and end times. Evaluate bundled engines first,
  such as whisper.cpp and sherpa-onnx.
- Treat [ML Kit speech recognition](https://developers.google.com/ml-kit/genai/speech-recognition/android)
  as a secondary candidate. It is in beta, its best mode runs only on select
  devices, and it returns word timings only for audio streamed at real-time speed,
  so a 15-hour book would take about 15 hours. Its faster file mode has no word
  timings.
- Download speech models on demand and show their size first. Support removing
  them, and hide the feature on devices or for languages that cannot run it well.
- Run transcription as a persistent, cancellable job in its own worker, so it holds
  up neither the UI nor the engine.
  Work in short chunks, save each one as it completes, and resume after restart.
  Start with the current chapter and work ahead of playback, then offer the whole
  book. Default to whole-book jobs while charging, and pause for low battery,
  heat, or low storage. Plan for whole books to span several sessions, because
  Android 15 and later limit the relevant foreground services to
  [six hours a day](https://developer.android.com/develop/background-work/services/fgs/timeout)
  unless the listener opens the app.
- Store segments in SQL with the book, audio file version, time range, engine,
  model version, and language. Regenerate when the audio or chosen model changes.
  Removing a download keeps its transcript unless the listener deletes it too.

### Read-along

- Show the transcript during playback, highlight the current passage, and follow
  along as audio advances. Let the listener tap a passage to seek, scroll freely,
  and turn following off.
- Label the text as automatically generated. Expect errors in names and invented
  words, especially in fantasy; consider using the title, author, and description
  as vocabulary hints where the engine supports them.
- Show which parts are transcribed, in progress, or failed. Playback must never
  wait for transcription.
- Update highlighting without rebuilding the full transcript, and support text
  scaling, screen readers, and reduced motion.
- Consider full-text search within transcribed books as a follow-up.

### Delivery and verification

Series and author metadata:

1. **Prototype:** match a varied sample of owned books against each source,
   including Mistborn, a multi-author series, and a book in several series.
   Measure match rate, wrong matches, and series completeness, and choose a source
   using thresholds set beforehand.
2. **Metadata source:** add the client, account connection, matching, and cache.
3. **Series pages:** add unowned books and match correction.

Transcripts and read-along:

1. **Prototype:** transcribe the same sample chapters with each candidate engine
   on a recent flagship and an older mid-range Android phone. Measure accuracy,
   timestamp drift, speed relative to audio length, battery use, heat, memory,
   and model size. Set minimum thresholds before testing, and stop if no engine
   meets them.
2. **Transcription jobs:** add the repository, model management, storage, and
   resumable jobs.
3. **Read-along:** add the synchronized transcript view and seeking.

Test metadata with fake responses: edition matching, duplicate series, ambiguous
matches, saved corrections, rate limits, expired tokens, and offline use. Test
transcription with a fake engine: chunk boundaries, cancellation, restart
recovery, partial transcripts, changed audio, and seeking. Use public-domain
recordings as fixtures. Before starting transcription, reassess Libro.fm's
announced ebook and LibroSync features in case supported text or timing data
makes some of this unnecessary.
