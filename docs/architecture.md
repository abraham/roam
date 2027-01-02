# Architecture

Where code goes, what it may use, and why. Record rules, limits, and measurements here as
they are implemented.

The goal is that scrolling stays smooth and everything opens right away:

1. **One isolate draws, another does everything else.** Drawing has about 8 ms per frame.
   Requests, JSON, the database, and files are up to the engine, which has its own
   isolate.
2. **Everything arrives ready to draw.** The engine works out ahead of time whatever it
   can, once.
3. **What is already there shows first.** Libro.fm is asked after that.
4. **A change rebuilds what changed.** Progress on one book rebuilds one row, not the
   library.
5. **Everything has a limit**, such as downloads and covers.
6. **The database is the source of truth.** It has progress and bookmarks that can exist
   nowhere else, so nothing deletes it to recover from an error.

## Packages

| Package | Owns | Must not use |
|---|---|---|
| `librofm` | Libro.fm authentication, requests, models, pagination, and errors | Flutter, app storage |
| `hardcover` | Read-only access to the book catalog of Hardcover, and connecting an account to it | Flutter, app storage |
| `roam` | Everything else: UI, state, playback, persistence, downloads, and Android | |

`roam` depends on `librofm` through the Dart workspace, never the other way
around.

`librofm` gets its `Dio` from the engine, and waits at most 30 seconds at a time where
that sets no timeouts. Its exceptions separate a rejected login from every other
failure, to ask for signing back in. Its models compare by value, so the engine can tell
which books changed. See [libro-fm-api.md](libro-fm-api.md) for what it relies on.

`hardcover` relies on the [documentation of its API](https://docs.hardcover.app/api/getting-started/),
which is in beta:

- Its queries are in [queries.dart](../packages/hardcover/lib/src/queries.dart), and worked
  with the real catalog in December 2026. `tool/check_catalog.dart` tries them with a
  token of your own.
- Of 197 audiobooks from Libro.fm's store, it knew 112 by their ISBN, and 84 more by title
  and author. So matching needs both.
- The first search result was wrong for 15 of 60 books, such as a study guide. Compare the
  title and the authors, and then take the one with the most readers.
- Some books are there twice. An ISBN can lead to the one that hardly anyone has, which
  can be missing from its series. Compare titles too before a book counts as not owned.
- More than 30 series were tried, and had each main book, once and in order. Those are
  the ones at whole numbers from 1 on.
- What is between those is often a story in an anthology, half a book, or a translation. The
  Dresden Files has 36 of them.
- Books that aren't out have a date in the future, only a year, or neither.
- Famous authors have hundreds of books there, such as 604 for Stephen King and 561 for
  Jane Austen. Most are translations and parts with a handful of readers.
- Most covers are of paperbacks. Many audiobooks have a square one, and some a tiny one.
- About half of 39 other books in them could be found in Libro.fm's store with an ISBN from
  Hardcover. A third had no ISBN of an audiobook.
- Hardcover plans to limit how deep queries go. These go deeper than the 3 levels it has
  mentioned, as do the examples in its documentation, so they can need to be split.
- People connect their own account with OAuth, which needs an app that is registered with
  Hardcover. Its ID isn't secret. Only ask for `read:catalog`.
- A refresh token works once. Using it twice disconnects the account, so only one thing
  can refresh at a time, and the new one has to be saved first.
- Rate limits count for the whole account, and only for top-level fields.

## Layout of `roam`

```text
packages/roam/lib/
  main.dart
  start.dart           # connects the engine, Android, and the stores
  engine_client.dart   # starts the engine and carries messages
  model/               # commands, events, and view objects
  engine/              # runs in its own isolate, one folder per domain
    run_engine.dart    # entry point of the isolate
    engine.dart        # passes each command to its domain
    track_timeline.dart  # converts between tracks and time in the file
    accounts/  artwork/  bookmarks/  catalog/  database/  downloads/  library/
    progress/  sync/
  browser/             # opens pages, and hears when one leads back
  frame_recorder.dart  # logs how fast the app is, for the scripts in tool/
  jobs/                # asks Android for time to download and refresh
  playback/            # controls the audio player
  ui/
    stores/            # what is shown, as ValueListenables
```

Folders without code hold a `.gitkeep`. Delete it when adding the first file.

## Messages

- [start.dart](../packages/roam/lib/start.dart) starts the engine before Flutter's
  binding. Commands sent before it is ready
  wait in [engine_client.dart](../packages/roam/lib/engine_client.dart).
- Commands and events are sealed classes in
  [messages.dart](../packages/roam/lib/model/messages.dart), so the analyzer finds
  every place that has to handle a new one.
- `OpenLibrary` has a number that goes up with each request, and its answer repeats
  it. [LibraryStore](../packages/roam/lib/ui/stores/library_store.dart) ignores
  answers to earlier ones. Do the same for everything else that can be asked twice.
- `LibraryLoaded` has all books, for a new view only. After that,
  [Library](../packages/roam/lib/engine/library/library.dart) knows what the UI has,
  and sends what is different: `BookChanged` for one book, and `LibraryChanged` for
  several, their order, or the one to continue with. Call its `sendChanges` after
  changing more than one book.
- An error that nothing expected is logged without its message, which could be
  private, and the engine continues. If it is about a command, the UI gets a
  `CommandFailed` with that command, also when there is no engine. So every command is
  done or fails, and nothing waits in vain. A new command has to be handled in `_fail` of
  [AppStore](../packages/roam/lib/ui/stores/app_store.dart): it is either a question
  of a page, or a change that the listener can try again. Those stay in a banner on
  every page until then, unless the same was changed again since. If the engine can't start, or stops, there is one
  `EngineFailed`. The library then shows an error with a button that starts a new
  engine and asks for everything again.

## Android

The Kotlin code is in
[android/app/src/main/kotlin](../packages/roam/android/app/src/main/kotlin/dev/abraham/roam).

- **One Flutter engine per process.** `DartRuntime` has it, and the activity, playback,
  and download jobs all use that one. So there is one engine isolate, and nothing else
  ever writes to the database. It also means that Dart keeps saving the position after
  the screen is closed. Never create another `FlutterEngine`.
- **Dart runs without a screen.** A job can start the process, which runs `main` as
  usual. Don't assume in Dart that someone is looking.
- Android can't send messages to background isolates, so the UI isolate passes them
  on: [AppStore](../packages/roam/lib/ui/stores/app_store.dart) connects the engine
  to [Player](../packages/roam/lib/playback/player.dart) and
  [DownloadJobs](../packages/roam/lib/jobs/download_jobs.dart). Each has a channel
  in Kotlin. Dart calls `attach` first, so nothing is sent before it listens.
- Backups are off, since they would have the login.

### Connecting Hardcover

[Connection](../packages/roam/lib/engine/catalog/connection.dart) connects an account of
Hardcover, which is separate from the one of Libro.fm.

- Only builds with `HARDCOVER_CLIENT_ID` have it in the settings. `release.yml` takes the
  ID from the GitHub variable of that name.
- Hardcover only accepts the redirect URI `dev.abraham.roam:/hardcover`. `RedirectActivity`
  gets it, starts Dart if Android stopped the app in the meantime, and goes back to the app.
  That also closes the page.
- Every app and website can open that URI, so an answer that doesn't belong to the sign-in
  is ignored, and the sign-in still waits for the right one.
- What the sign-in needs, and the tokens after that, are in Android's secure storage.
  Removing the account deletes them too, and signing out doesn't.
- Someone can disconnect while Hardcover answers. The answer is still waited for, to revoke
  its tokens. The account would stay connected there otherwise.
- Ask Hardcover only through `Connection.ask`. It has the one `HardcoverClient.connected`
  of the account, which replaces the access token right before it ends, or when it is
  rejected, and never twice at the same time. The new tokens are saved right away. If
  Android stops the app between Hardcover's answer and that, the account has to be
  connected again.
- If Hardcover refuses to replace it, the settings offer to connect again. Without a
  network, the account stays connected.
- `--dart-define=HARDCOVER_EXPIRED=true` treats the access token and all answers as too
  old at each start. It logs `CATALOG_REFRESHED` when there are new tokens.

### Looking up books

[Catalog](../packages/roam/lib/engine/catalog/catalog.dart) finds out which book of
Hardcover each one in the library is, and which series that is in.

- It runs after connecting, and after each update of the library, for books that are new
  or were looked up more than 30 days ago. That includes those that weren't found.
- First it asks for all of them by ISBN and by title, in a few requests. The rest are
  searched for one by one, with a pause, since other apps share the limit.
- [match.dart](../packages/roam/lib/engine/catalog/match.dart) decides which one it is.
  The main title and the last name of an author have to be the same, and subtitles can't
  contradict each other. An ISBN alone is enough too, unless it is at a book with another
  title and one with the right title exists. Of several, the one with the most readers
  wins. This found 194 of 197 books of Libro.fm's store, without a wrong one.
- When there were too many requests, it waits once for up to a minute, and goes on with
  what wasn't asked before. If that isn't enough, it goes on after the next update of the
  library.
- Disconnecting deletes the answers. They stay if Hardcover ended the connection.
- The listener can correct a book from its menu, from the list of those that weren't found
  in the settings, or by saying that they have one that a series page has as missing.
  [match_page.dart](../packages/roam/lib/ui/match_page.dart) has the pages for that.
- What they chose is in `catalog_choices`, since nothing else knows it. `writeMatches`
  never replaces it, whatever a lookup finds, and disconnecting keeps it. Only removing the
  account deletes it. A choice can also be that Hardcover doesn't have the book.
- A choice works right away and without a network, with what is known from the search or
  the series. After that, the book is looked up by its ID. If it was merged into another at
  Hardcover, the choice follows. If it was deleted, Roam finds the book by itself again.

### Whole series

The page of a series has the books that the listener doesn't have too, if Hardcover knows
it. [series.dart](../packages/roam/lib/engine/catalog/series.dart) decides what is on it.

- Libro.fm has only a name for a series, and Hardcover can have a book in several. The one
  with the same name is taken, then one with a similar name, then one where the books have
  the same numbers. Otherwise the page only has the books in the library.
- It is asked for when its page is opened, in one request, and again after 30 days. What is
  saved is shown until then, also without a network. `GroupOpened` comes first with the
  books in the library, and again with the others.
- A book in the library must never be there as missing too. If its book at Hardcover isn't
  in the series, the one at the same place or with the same title and author counts. The
  title doesn't if the listener chose another book. What only Libro.fm has in the series is
  added by its number.
- All main books are shown. Side stories that the listener doesn't have are left out if
  there is no audiobook, or if they have less than 1 reader for every 200 of the most
  popular book. So are collections, but the books in one that the listener has say so.
- What isn't out yet is in a section of its own, and doesn't count as missing.
- What is on the [wishlist](#wishlist) is always shown, also on the page of an author, and
  says so. It is found by its ISBN, or else by its title and author.
- If Libro.fm doesn't say which series a book is in, its page has the one from Hardcover.

### All books of an author

The page of an author has the other books too, if Hardcover knows them.
[author.dart](../packages/roam/lib/engine/catalog/author.dart) decides what is on it, and
[missing.dart](../packages/roam/lib/engine/catalog/missing.dart) has the rules that series
have too.

- The author is who wrote the matched books at Hardcover and has the same name. Without a
  matched book, the page only has the books in the library.
- It asks for the 300 most popular books, which takes up to 3 requests. They are saved and
  asked for again like a series.
- A missing book is there if it has an audiobook, or isn't out yet, and has at least 1
  reader for every 200 of the author's most popular one. Hardcover doesn't know all
  audiobooks, so the main books of a series don't need one, unless they are comics or
  another book is at the same place. Books with more than 4 authors are anthologies, and
  are left out. This leaves 10 of Jane Austen's.
- So the page never says how many books there are in all.
- Books are in the series that Libro.fm says, even if Hardcover has a part of it as the more
  important one. A series that only Hardcover knows needs at least two books on the page.
- Such a series can be one that the listener has nothing of. It is found by its name among
  all books that were saved.

`catalog_books` has every book of Hardcover that was seen once, for matches, series, and
authors together.

### Getting a missing book

[Store](../packages/roam/lib/engine/catalog/store.dart) finds the books that the listener
doesn't have on Libro.fm, when they open one.

- It asks for the ISBNs of the audiobooks that Hardcover knows, 4 at a time and up to 12.
  The best one has the same title and author. If only the author is the same, such as for a
  translation, the sheet says what it is called. Any other is a mistake.
- Hardcover doesn't know all ISBNs, so not finding one says nothing. The button then leads
  to a search on Libro.fm. It does that while Roam is still looking too, so nobody waits.
- The requests don't have the login, so Libro.fm doesn't learn who looks at which books.
- For a book on the wishlist, the button leads to the edition that is on it.
- The answers aren't saved, since what is for sale changes.
- The library is updated as soon as the listener is back from the store.

### Refreshing

`RefreshWorker` asks Dart to refresh the library, and starts it if it isn't running.
WorkManager runs it every 12 hours while there is a login. After a refresh that failed
for a reason that can go away, another one tries again as soon as there is a network,
and waits longer each time. The app also refreshes when it starts, and when it is opened
again after more than 15 minutes.

### Playback

`PlaybackService` is a Media3 session service with ExoPlayer. It handles audio focus,
unplugged headphones, the notification, and headsets.

- A book is one item in the player. Android, headsets, and other apps get a `ChapterPlayer`
  instead, where the chapter that plays is all there is, so their seek bar and times are about
  that. It has another item for each chapter, or Android wouldn't hear about the next one.
- Only Roam itself uses the player below that, with the whole book. Everything that is saved
  is from there. `PlayerChannel` is still connected to the session, which starts the service
  and keeps it.
- Previous and next lead to chapters. The notification has room for skipping by seconds only.
  Previous leads to the start of the chapter, or to the one before in its first 3 seconds, as
  in [AppStore](../packages/roam/lib/ui/stores/app_store.dart).
- The skip buttons of the app, Android, and headsets go as far as the settings say.
  ExoPlayer can't change that once it is built, so `ChapterPlayer` does it. Dart tells
  Kotlin when it starts, and `Skips` keeps it for as long as the process lives.
- Play on a headset continues the last book when the app isn't running. Android starts
  the service, which starts Dart and asks it for the book.

The player says where it is on every change, and every 5 seconds while playing. The UI
works out the time in between.

### Speed

Speeds are in percent, from 50 to 300. A book has its own once the listener chose one,
and the one from the settings before that. The player keeps the pitch.

Positions, chapters, and bookmarks are always in the time of the audio, so the speed
never moves them. Right after a change, the player only estimates where it is, so Kotlin
waits a moment before it tells Dart. What is left is shown at the speed of the book, also in
the library. The page of a book has its length both ways.

### Sleep timer

`SleepTimer` is next to the player in Kotlin, so it doesn't depend on Dart or the screen.

- It only counts while a book plays. After a pause of 30 minutes, or at the end of the
  book, it is off.
- It fades out for the last 10 seconds, or 2 seconds at the end of a chapter, where the
  book is still being read.
- The end of a chapter is found again after every jump, so it is always about the chapter
  that plays.
- The place where it paused is saved as a bookmark of its own kind, one for each book.

### Downloads

- `DownloadJob` is a user-initiated data transfer job. It only provides time and a
  notification. The engine downloads, one book at a time, until the queue is empty.
- The queue is in the database. If the connection is lost or Android stops the job, the
  book stays queued, and Android starts the job again later. Android refuses new jobs
  while the app isn't on the screen, such as when a headset started it, so the app asks
  again every time it is opened. Without a login, it
  continues after signing in. After any other problem, the listener has to try again.
- The notification needs a permission, which Android asks for without saying why. So Roam
  explains it first, once, when the listener starts a download. The download has started
  by then, and works whatever the answer is.
- A partial file has the extension `.part`. It continues only if the server confirms
  with its `ETag` or `Last-Modified` that the file is the same.
- The access token isn't sent to the servers that have the files and covers.
- Without a login, downloads stop and keep what they have. They continue after signing
  in.
- A download needs space for what is missing and 200 MB more, for the rest of the
  device. The free space comes from Kotlin, since Dart can't ask for it.
- When the engine starts, it deletes files that belong to no download. One that finished
  right before the app was stopped isn't downloaded again.

### Wishlist

Roam shows the wishlist of Libro.fm, but can't change it.

- It is asked for after the library, in the same refresh. If only that fails, the refresh
  still worked, and the wishlist from before stays.
- The table `wishlist` is apart from `books`, so nothing takes a wish for a book that can be
  played. What the listener has by now is left out, also if Libro.fm still has it.
- `WishlistChanged` has all of it, in Libro.fm's order.

## Data

- [database.dart](../packages/roam/lib/engine/database/database.dart) opens the
  database. If it can't be opened, the app says so and leaves the file alone. Everything
  else is in parts of it, with one extension of `AppDatabase` for each topic, such as
  [positions.dart](../packages/roam/lib/engine/database/positions.dart). Only they can
  use SQL, and the others only see `AppDatabase`.
- [migrations.dart](../packages/roam/lib/engine/database/migrations.dart) has the
  schema as a list of migrations. Only add to it.
- [stored.dart](../packages/roam/lib/engine/database/stored.dart) has what it reads
  and writes. Types with many fields are classes, and all of their fields are required, so
  the analyzer finds every place that has to know about a new one. Change progress and
  bookmarks with `copyWith`, never field by field.
- The token is in Android's secure storage, and never in the database.
- The account stays when its login is rejected, and only that account can sign in
  again. Books that are removed from the library stay in the database, and are shown
  while they are downloaded.
- Signing out only deletes the token, and tells Libro.fm if it can be reached. Removing
  the account deletes every table's rows, the audio, and the covers.
- What Libro.fm says replaces the library in one transaction. The table `refreshes`
  has when that last worked, and how it last failed.
- Positions are stored as Libro.fm does: a track, counted from zero, and the time since
  its start. [TrackTimeline](../packages/roam/lib/engine/track_timeline.dart)
  converts them to time in the file. That time is stored too, since the tracks are gone
  once a download is removed.

### Progress

[PositionSync](../packages/roam/lib/engine/sync/sync.dart) keeps it the same here and
in Libro.fm. The latest change wins, which is Libro.fm's own rule.

- Every change waits in `positions` until Libro.fm has it, with the time of listening.
  It is sent 2 seconds after pausing, every 5 minutes while playing, and after each
  refresh. If that fails, WorkManager tries again when there is a network.
- If a position can't be saved, such as when the storage is full, every page with books
  says so. The engine keeps the position in memory, continues from there, and tries
  again every 5 seconds. It is only lost if the app stops before that works. Everything
  that decides something has to use this position, and moving and marking are kept apart,
  each with its own time. A place from another device that can't be saved is kept there
  too.
- Only listening is a change. The player also sends its position when a book is opened,
  and saving that would replace what another device did in the meantime.
- Changes from Libro.fm arrive with each refresh. Playing a book asks about that one
  first, for at most 2 seconds, unless there was an answer in the last minute. A headset
  starts the player without asking, so then nothing is saved until there is an answer,
  and the player goes to the newer position.
- Apart from that, a book that plays never jumps to another position.
- The book to continue with is the one that was played last, of those that are downloaded
  and not finished. Marking a book isn't listening to it.
- Marking a book as finished isn't moving either, so `moved_at` keeps the time of the position.
  Before a mark is sent, Libro.fm is asked for the position, since it can have a newer one.
- If the clock of this device is behind, a change gets the time of the one before it
  plus a millisecond, since Libro.fm would ignore it otherwise.
- Libro.fm stores `hidden` along with a position, so nothing is sent before the library
  says whether the book is hidden.
- Archiving a book sets `hidden`, and is a change like marking it as finished, but the
  time of listening stays, unless both are sent together. A book that was never played
  gets the position 0, since a change can't be sent without one. What the listener chose waits in `positions.wants_hidden`, and
  `books.is_hidden` is what Libro.fm has. An answer from before `hidden_at` doesn't count
  for that. Libro.fm needs a few seconds to know a change everywhere, and the next
  position would send the old value back.
- Positions that were saved before Libro.fm was asked about the book are marked with
  `is_before_sync`. For those, the one that is further along wins once, so trying out the
  app early can't take anyone back.
- A book is finished with less than a second left, or when the listener says so. Playing
  it again makes it unfinished after a minute. It starts over only if it was in its last
  5 minutes, so that marking it by mistake doesn't lose the place.
- If the audio doesn't have a position, it stays until the listener chooses where to
  continue. That is when the track doesn't exist, or is more than a minute too short. If a
  headset starts such a book, it is paused, and nothing is saved.

### Chapters

They are the tracks of the audio that was downloaded, so a book has them after its
download. About half of the books have no titles, and show "Track 3" instead. Whether the
M4B files have chapters of their own isn't known, and nothing reads them.

### Bookmarks

[Bookmarks](../packages/roam/lib/engine/bookmarks/bookmarks.dart) are stored like
positions, with their time and chapter title, so they stay readable after the download
is removed.

- Libro.fm's own are copied with each refresh. If a book has one that can't be read,
  nothing about its bookmarks changes, so none is taken for deleted.
- Nothing is sent back, since how to do that isn't known. New ones, notes, and deletions
  stay on this device. `is_edited` and `is_deleted` keep a refresh from undoing them, until
  the bookmark changes in Libro.fm again.
- Removing the account says how many would be lost.

### Settings

They are in the table `settings`, and stay when the account is removed. The engine sends
them when it starts, before anything can play.

### Finding books

- The engine sends each book with its state and `searchText`, which has everything to
  find it by. [fold](../packages/roam/lib/model/fold.dart) takes away case, accents,
  and punctuation, there and in what is typed.
- Filters and search only compare those, so
  [LibraryStore](../packages/roam/lib/ui/stores/library_store.dart) does it right away
  in the UI isolate. A book that changes appears or disappears by itself.
- Archived books are only in the library with the filter for them. They are never offered
  to continue with, also not to a headset. Search has them last, and the pages of groups,
  such as authors, have them too, since a series would look incomplete otherwise. Both
  show that they are archived.
- The [wishlist](#wishlist) is next to the filters, but it replaces the library. So it turns
  them off, and they turn it off. Its books lead to Libro.fm. Search doesn't have them.
- Archiving a book here removes its download, or stops it. Undoing that right away
  downloads it again. Archiving it on another device leaves the download here, until the
  listener removes it. The library suggests that.
- The engine sorts the library, by what the listener chose in
  [order.dart](../packages/roam/lib/engine/library/order.dart). Authors are sorted by
  the last word of their name, which is a guess. The books in progress come from the
  engine too, the first 20 of them in the order they were played.
- Authors, narrators, series, genres, and publishers have no IDs in Roam, only names.
  [groupKey](../packages/roam/lib/engine/library/groups.dart) makes one from the name,
  which is the same for "J.R.R. Tolkien" and "J. R. R. Tolkien", or with and without "The"
  and "Series". Two authors with the same name can't be told apart, and neither can two
  series, so the authors are shown with every book.
- The books of an author are apart by series. Those of a narrator, genre, or publisher are
  in the order of the library.
- Series are in the order of their numbers, and books without one come last. The page
  only says how many books there are if Hardcover knows the [whole series](#whole-series).

### Covers

[Artwork](../packages/roam/lib/engine/artwork/artwork.dart) downloads them, 8 at a
time with up to 60 waiting.

- They are a cache of 200 MB. The ones that were shown the longest ago are deleted
  first, and Android can delete any of them.
- The cover of a downloaded book is moved to the folder of the books, doesn't count,
  and stays until the download is removed.
- Each has a dark color, found in another isolate since decoding is slow. It is the
  placeholder, and the background of the book's page.
- Rows ask for a cover when they are built.
  [CoverStore](../packages/roam/lib/ui/stores/cover_store.dart) sends all requests of
  a frame at once.

## UI

- Stores have a `ValueListenable` for each thing that changes on its own.
  [AppStore](../packages/roam/lib/ui/stores/app_store.dart) passes them the events.
- What is loaded is a [RemoteData](../packages/roam/lib/model/remote_data.dart), and
  every page shows all four states of it. The engine mostly answers within milliseconds,
  so [loading.dart](../packages/roam/lib/ui/loading.dart) only says that something is
  pending after 300 ms. An answer stays while the same is asked again, also if that fails.
- Pages ask through [Questions](../packages/roam/lib/ui/stores/questions.dart), with
  `open` in `initState` and `close` in `dispose`. Only what an open page shows is asked
  for again when the library changes.
- A page stays mounted while others cover it. Only move what is on the screen, such as
  with [PositionBuilder](../packages/roam/lib/ui/position_builder.dart).
- The library is the home page, and other pages open on top of it. There is no
  navigation bar, which leaves the bottom of the screen for the player.
- [PageBar](../packages/roam/lib/ui/page_bar.dart) is the bar at the top of every page. It
  is transparent, and pages set `extendBodyBehindAppBar` to scroll under it. A shade fades
  in then, in the color of the cover if the page has one. It is as strong as the title
  needs to be readable over other text.
- Start every page that scrolls with `PageStart`, or use `PageList`. That pins the space of
  the bar, so a keyboard or a screen reader never scrolls to something behind it. A large
  title is a `PageTitle` in the page, and the bar shows it once that is gone.
- [PlayerBar](../packages/roam/lib/ui/player_bar.dart) floats over the bottom of the pages:
  the cover, which opens the player, the most used controls, and the chapters. There is no
  space for the title, so the cover has it as a tooltip and for screen readers. A line along
  its bottom shows how far the book is. It starts and ends where the round corners do.
- A page with it sets `extendBody`, so it goes on behind the bar. Inside of the `Scaffold`,
  the padding at the bottom is as high as the bar. End every page with that, or something
  can't be reached. The bar never hides while scrolling, and isn't see-through, which would
  cost time in every frame.
- Every page has a bar of its own, and the player none. The bar is a hero, so it stays
  where it is while pages change, also while someone swipes back. Its cover is another one
  on top of it, since it moves to the player, and a hero can't be in another. They are
  above the pages then, and ignore taps until the change is over, 0.3 seconds later.
- The bar grows into the player, and the cover of a book into its page, with
  [GrowingRoute](../packages/roam/lib/ui/growing_route.dart). That is the whole page, scaled
  and cut to a shape between the start and the screen, under the color of the start, which
  fades. The page below stays where it is. The animation itself slows down, and neither the
  shape nor the cover has a curve, so they stay together, also when someone lets go of a
  swipe. For that, set `movesWithPage` for the cover of such a page.
- What the page came out of is looked for again when it closes, since the page below can
  change in the meantime. If it is gone, the page fades. The bar isn't looked for:
  `PlayerBar.placeOn` has to match where it is.
- "Continue" on the card in the library turns the card into the player. Starting a book can
  take two seconds, so the player shows what the library knows about it until then, without
  anything to control. While `PlaybackStore.continuing` is set, the card stays and there is
  no bar, although the book may play already. After that, the player closes into the bar. If
  the book can't be started, it closes into the card by itself.
- Flutter remembers the size of a hero from when its page was covered. Playback can start
  after that, so the bar only relies on the size of the one that is shown.
- Open pages with `openPage` from
  [page_route.dart](../packages/roam/lib/ui/page_route.dart). Flutter moves pictures of
  the pages, and the usual route takes them while the heroes are still on the page. The bar
  would be there twice, and one of them would move away.
- That route also takes the focus from a text field when a page opens on top of it. While
  someone swipes back, Flutter gives the focus to what had it before, which would open the
  keyboard for a page that is covered.
- While a book plays, only what depends on the position is built every second.
- The design is in [theme.dart](../packages/roam/lib/ui/theme.dart). It is always
  dark and nearly neutral, so covers have the strongest colors. There is one accent
  color, for what can be done. The background is also in `res/values/colors.xml`, so the
  window doesn't flash while the app starts.
- The logo is a sound wave as a mountain range, with the sun. It is drawn in
  `res/drawable/ic_launcher_foreground.xml`, also for themed icons and the splash screen,
  in `res/drawable/ic_notification.xml`, in [logo.svg](logo.svg), and in
  [social.svg](social.svg). Change all of them together.
  [logo.png](logo.png) is [logo.svg](logo.svg) in 1024 by 1024 pixels, for where an SVG
  doesn't work. Export it again after a change.
- [social.png](social.png) is what links to the repository show, once it is uploaded in
  the settings on GitHub. It is [social.svg](social.svg) in 1280 by 640 pixels. The text
  there is Roboto as shapes, so it looks the same without the font.
- The library is a grid of covers, with the state of each book drawn on it. Text is what
  matters in search, so that has rows. So does the library with large text, since there is
  no space for it below a cover.
- Above the books in progress, the library suggests at most one thing to do, the most
  important one. [NextAction](../packages/roam/lib/ui/next_action.dart) decides which.
  Signing back in comes first, also while there is a filter. Then comes removing the
  downloads of archived books, except for the one in the player, and then continuing with
  the last book. Only a card that is turning into the player goes before everything, since
  the player can close into it again.
- The page of a book is in the order of what it is for: which book it is, listening to it,
  what it is about, and what it has in common with others. What is done once per book, such
  as archiving it, is in the menu at the top.
- A few controls open in a sheet at the bottom. The chapters and the bookmarks of a book
  open in one at the side, where a long list has the whole height. It is a `Scaffold`, so
  it shows messages that would be behind it otherwise. Both are in
  [sheet.dart](../packages/roam/lib/ui/sheet.dart).
- What opens over a page has a thin line as its edge, as sheets and menus do. The page
  behind is almost black, so a color alone is hard to see.
- What a book has in common with others is a chip on its page: authors, series, narrators,
  genres, and the publisher. [GroupPage](../packages/roam/lib/ui/group_page.dart) is
  the library with only those books. It opens on top, so going back leads to the book, and
  has filters of its own. It shares the grid in
  [book_grid.dart](../packages/roam/lib/ui/book_grid.dart) with the library.
- The page of a series can download all of its books that the listener has, in the order of
  the series. It leaves out the archived ones, and those that Roam can't download.
- Books that the listener doesn't have are darker, say so, and open a sheet that leads to
  Hardcover. Any filter hides them. All of their cover is visible, since many are higher
  than wide. Those on the wishlist have a heart.
- A long press on a cover has the main button and the menu of its page. Screen readers
  get the main one as an action, and a label with everything that the cover shows.
- A page can have the same book twice, such as in the grid and in the books in progress.
  Then each cover needs its own `heroTag`, also for the page that it opens, or that would
  shrink into the wrong one.
- Android makes large text less larger than small text. Use `textScaleOf` to decide about
  the layout, and never `scale` with the size of something else.
- Controls are Material 3 Expressive wherever Flutter has it. Set that in the theme, not
  for single buttons.
- Everything that is only shown by color, a line, or a gesture is also there as text or
  a button, such as "Update library" in the settings for pulling down.
- The seek bar of the player and its times are about the chapter that plays. Only a book
  without chapters has one for all of it. The line in the bar at the bottom of the pages is
  about the whole book.
- The seek bar moves as far as the skip buttons for screen readers and keyboards. A
  slider would move by 5%, which is half an hour in a long book.
- Covers move between pages, unless animations are turned off in Android. They start right
  away, and pages open in 300 ms instead of Flutter's 450.
- [app_test.dart](../packages/roam/test/ui/app_test.dart) checks every page for
  contrast, labels, touch targets, and large text on a small screen. Add new pages
  there.

## Import rules

[layers_test.dart](../packages/roam/test/layers_test.dart) checks these:

- `ui/` does not import the engine, or packages for requests or storage. Add new
  packages of that kind to the list in the test.
- `model/` does no I/O and does not import other layers.
- `engine/` does not import `ui/`, `browser/`, `jobs/`, or `playback/`.
- Outside of `engine/`, only `engine_client.dart` imports it, and only
  `run_engine.dart`.
- Only `engine/` uses `librofm` and `hardcover`.
- The entry file of an engine domain has the name of its folder, such as
  `engine/library/library.dart`. Everything else in the folder is private to it.

It also checks that nothing calls `DateTime.now()`. Use `clock.now()` of `package:clock`,
so that tests decide what time it is. In widget tests, `pump` moves that clock along. In
[engine_test.dart](../packages/roam/test/engine/engine_test.dart), the time stands
still until `device.pass`, which also runs the timers of the engine that are due. Never
wait there for real time to pass.

Imports within `roam` are written as `package:roam/…`, which the analyzer
enforces, so that the test recognizes them.

## Measurements

Both scripts install an app of their own with 1,000 made-up books, so the real one is left
alone:

- `tool/fling.sh` prints frame times while flinging, events that took longer than a
  millisecond, and how long pages and filters take. With `--busy`, it downloads and
  plays at the same time, and also opens the player.
- `tool/cold_start.sh` prints how long the stored library takes to appear.

Both on a Pixel 11 Pro XL with Android 17 at 120 Hz, in December 2026. A cold start is
measured in release mode, and everything else in profile mode. The results with `--busy` are
from two runs after the bars started to float over the pages, and pages to grow out of
covers. The others, and the play tap, are from one run before that:

| Measure | Result | With `--busy` | Target |
|---|---|---|---|
| Cold start to the stored library | 150 to 216 ms | | under 500 ms |
| UI time per frame while flinging, p99 | 5.35 ms | 5.63 ms | under 8 ms |
| Raster time per frame while flinging, p99 | 6.47 ms | 7.04 ms | under 8 ms |
| Frames over 16 ms in 30 seconds of flinging | **1** | **1** | 0 |
| Longest time to apply an event | **2.61 ms** | **3.05 ms** | under 1 ms |
| Book tap to its details, and back | 12 to 46 ms | 9 to 39 ms | under 50 ms |
| Player bar tap to the player, and back | | 14 to 28 ms | under 50 ms |
| Filter tap to its results | 22 to 32 ms | 10 to 33 ms | under 50 ms |
| Play tap to the player saying that it plays | | 158 ms | under 300 ms |

- The floating bars and the animations didn't make flinging slower. Of five versions from
  before to after them, flung through three times each, the raster p99 was 6.3 to 6.7 ms on
  average.
- **While it only plays**, with everything downloaded already, the raster p99 is higher and
  mostly over the target: 7.5 to 9.1 ms, also before the bars floated. `--busy` deletes the
  data of the test app first, so that it always downloads, and results can be compared.
- The frames over 16 ms took 20 to 24 ms to raster, and up to 2.8 ms in Dart.
- 99% of the events took up to 0.09 ms, and up to 0.30 ms with `--busy`.
- There is no target for the frames while a page opens or closes. The slowest one of each
  took 2 to 10 ms, and 9 to 21 ms with `--busy`, where 8.3 ms is the time for one.
- Playing was measured right after a cold start, where the player has to start too.

Not measured yet: an older phone.

An emulator says nothing about a phone, but can compare two versions: author and series
pages, search, and filters didn't change its frame times. Making 1,000 books searchable
takes 3.5 ms in the engine, and a search 0.4 ms, on an M-series Mac.

What was tried on an emulator with Android API 37, with generated audio unless noted:

- Killing the app while downloading, and starting the job again without a screen: it
  continued with the partial file. Opening the app then used the same engine.
- Playing in airplane mode with the screen off, and after swiping the app away.
- Resuming at the saved position after a force-stop and a restart of the device.
- Playing a real M4B file made with `afconvert`.
- Refreshing from WorkManager while the app wasn't running.
- Removing a download, and removing the account, which left no files or rows.
- Previous and next from outside the app, and the controls in the notification.
- The seek bar of the notification, in a chapter and on into the next one, also while that
  starts by itself. What was saved was the right place in the book each time (on API 36).
- Play from outside the app while it wasn't running, also with nothing to continue.
- Playing the last chapter to its end, and starting over.
- A sleep timer of a minute with the screen off, which faded out and paused on time, and
  one at the end of a chapter at double speed.
- Starting a book from outside the app at its own speed, and skipping by other seconds
  than usual.
- Queuing a book, and a refresh from WorkManager starting the app: Android refused the
  download, and it began when the app was opened.
- Playing while the database couldn't save positions: the app said so, and continued from
  the right place.

**Syncing was only tried with the made-up Libro.fm**, which follows
[what is known about the API](libro-fm-api.md#save-positions).

On a phone, a real book from Libro.fm was downloaded and played, and kept its position.

Positions are only right in Libro.fm's own apps if the track lengths of a book add up to
its M4B file. The first time a book plays after the app starts, `adb logcat -s flutter`
shows both as `TIMELINE`. So far, one book was compared: its file is 10:31:16.557, and
its tracks are 0.171 seconds shorter.
