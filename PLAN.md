# LibroAM plan

## Vision

Build LibroAM, an open-source, independent Flutter client for Libro.fm, as a
dark, immersive, minimalist audiobook workspace. LibroAM is not affiliated
with, endorsed by, or sponsored by Libro.fm. The main screen is a library of
books, with clear actions to download and play them. Use modern Material
expressive patterns for motion, shape, and feedback without distracting from
book artwork or content. Support accessible contrast, text scaling, screen
readers, reduced motion, and keyboard navigation.

## Workspace

Use a Dart workspace with two packages and a shared, compatible Dart SDK:

```text
packages/
  librofm/   # Dart client for Libro.fm
  libroam/   # Flutter application
```

- **librofm** owns service authentication and API requests, response models,
  pagination, error mapping, and contract tests. Keep Flutter and app storage
  dependencies out of this package. Inject the HTTP transport and configuration
  so the client can be tested independently.
- **libroam** owns presentation, application state, playback, persistence,
  downloads, and platform integrations. Depend on `librofm` through the
  workspace. Define repositories at I/O boundaries for the Libro.fm client,
  file storage, SQL storage, and device media controls; inject implementations
  into application services so they can be replaced in tests.

First establish which Libro.fm integrations, authentication flows, metadata,
download and playback capabilities, and usage terms are actually available.
Do not assume undocumented endpoints or circumvent service protections. Design
capabilities and graceful fallbacks around what can be supported. Obtain
chapter and transcript data only from authorized sources and display transcripts
only when their use is permitted.

## Library and discovery

- Show cached owned books immediately, with artwork, listening progress,
  download state, and a resume action. Provide search and filters for downloaded,
  in-progress, and finished books.
- Offer book details, download/remove-download controls, and playback controls.
  Removing a download must not remove the book from the library or its progress.
- Show available chapters with titles and ordering, and let listeners navigate
  between chapters from book details and playback controls. Handle books without
  chapter metadata with a continuous-playback fallback.
- Offer an optional read-along mode that displays the book's transcript while
  audio plays. Use transcript timing data to keep the current passage in sync,
  follow along as playback advances, and let the listener navigate the text or
  turn following off. If timed transcript data is unavailable or playback is
  seeking, paused, or buffering, keep the text usable and avoid suggesting
  precise synchronization that the data cannot provide.
- Provide author and series views with links from each book. A series page
  orders known entries and distinguishes owned, unowned, in-progress, and
  finished books. For example, a Mistborn page should make those states easy to
  scan. Use stable IDs and persist relationships and ordering when available;
  handle missing or ambiguous metadata without inventing entries or ownership.
- Indicate stale data, offline status, pending work, and recoverable errors
  without blocking access to cached books.

## Offline-first data and playback

- Persist library metadata, chapters, transcript segments and their timing,
  authors, series, relationships, progress, and sync state in SQL. Store
  downloaded audio, permitted transcript data, and artwork in file storage; SQL
  stores their metadata and locations. Keep credentials in platform secure
  storage, never in logs or the database.
- Read the UI from local storage as the source of truth. Sync in the background
  when the platform permits, and refresh on launch, resume, or user request.
  Reconcile additions, changes, and removals transactionally without losing
  local downloads or unsynced progress. Record sync failures and retry with
  backoff; use incremental sync only if the service supports it.
- Save playback position locally during playback and on pause, interruption, or
  shutdown. Queue progress updates for sync if the service supports them.
  Define conflict handling using service-provided versions or timestamps when
  reliable; otherwise preserve local progress and surface conflicts rather than
  silently overwriting it.
- Track the playback chapter and transcript position alongside audio position.
  Map audio time to transcript segments using supplied timing metadata, update
  read-along highlighting without excessive UI rebuilds, and restore both
  positions when playback resumes. If alignment metadata is missing, retain
  chapter navigation and offer readable transcript text without timed
  highlighting.
- Manage downloads as persistent, cancellable jobs with progress, retry, and
  storage-space errors. Write to temporary files and atomically promote completed
  downloads; clean up incomplete files safely and recover jobs after restart.
  Respect platform background-execution limits and service permissions.
- Use a playback service and device media controls repository for play, pause,
  seek, chapter navigation, interruptions, and lock-screen/headset controls where
  supported. Offline playback uses complete local files; unavailable content
  should fail gracefully. Establish the initial supported platforms after
  checking plugin and service capabilities.

## Performance

Target 120 fps on capable devices: a frame has roughly 8.3 ms, including UI and
rendering work. Profile in release/profile mode on representative devices,
including large libraries and active downloads or playback. Track frame timing,
startup, memory, and scrolling; investigate missed frames rather than assuming
the target is always attainable.

Keep network, database, and file operations asynchronous and off the UI thread.
Move substantial parsing, image processing, and other CPU-heavy work to
isolates or appropriate native workers. Use platform-supported background
services for long-running work; account for plugins that require a particular
isolate. Flutter widget updates and rendering still run on their designated UI
and raster threads. Use paged queries, lazy lists, cached/resized artwork, and
small state updates to avoid blocking or unnecessary rebuilds.

## Delivery

1. **Validate feasibility:** document service permissions and supported
   operations, platform targets, background restrictions, and metadata sources.
2. **Foundation:** scaffold the workspace and packages; establish formatting,
   analysis, CI, dependency injection, the dark design system, and accessible
   navigation.
3. **Client and cache:** implement authentication and library retrieval in
   `librofm`, then SQL/file repositories, cached library browsing, and
   background reconciliation in the app.
4. **Listening:** add chapter metadata and navigation, reliable downloads,
   offline playback, progress persistence and sync where supported, and device
   media controls.
5. **Discovery and polish:** add author and series navigation, search and
   filters, transcript read-along with timed synchronization where available,
   accessibility refinements, and performance profiling.

## Verification

Add unit and contract tests for the client and repositories with fake service
responses, storage, and media controls. Cover pagination, failures, migrations,
sync conflicts, missing metadata, and download recovery. Add widget tests for
library, book, chapter, author, and series states, including offline,
read-along synchronization, and accessibility behavior. Exercise sign-in, sync,
download, restart, offline playback, chapter navigation, transcript seeking and
audio alignment, progress, and interruptions in integration tests on supported
devices. Run Dart/Flutter formatting, analysis, and targeted tests in CI; profile
frame timing separately on representative hardware.
