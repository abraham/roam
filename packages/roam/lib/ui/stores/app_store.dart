import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:roam/browser/browser.dart';
import 'package:roam/jobs/download_jobs.dart';
import 'package:roam/jobs/refresh_jobs.dart';
import 'package:roam/model/account_state.dart';
import 'package:roam/model/bookmark_view.dart';
import 'package:roam/model/catalog_state.dart';
import 'package:roam/model/chapter_view.dart';
import 'package:roam/model/load_problem.dart';
import 'package:roam/model/messages.dart';
import 'package:roam/model/playback.dart';
import 'package:roam/model/remote_data.dart';
import 'package:roam/model/settings.dart';
import 'package:roam/playback/player.dart';
import 'package:roam/ui/stores/account_store.dart';
import 'package:roam/ui/stores/bookmark_store.dart';
import 'package:roam/ui/stores/catalog_store.dart';
import 'package:roam/ui/stores/cover_store.dart';
import 'package:roam/ui/stores/library_store.dart';
import 'package:roam/ui/stores/playback_store.dart';

/// Everything that the UI shows.
///
/// Each store has one part of it, and knows nothing about the others. This tells
/// them what the engine sent, and passes messages between the engine and the
/// parts of Android that background isolates can't hear from.
final class AppStore {
  AppStore(
    this._sendToEngine, {
    required this.player,
    required this._jobs,
    required this._refreshJobs,
    required this._browser,
    required this._restartEngine,
  });

  /// After this long, the listener can have been somewhere else on another device.
  static const _shortPause = Duration(minutes: 1);

  /// Further into a chapter than this, going back leads to its start. Also in
  /// `ChapterPlayer`.
  static const _chapterStart = Duration(seconds: 3);

  static const _almostSame = Duration(seconds: 1);

  final void Function(Command) _sendToEngine;
  final Player player;
  final DownloadJobs _jobs;
  final RefreshJobs _refreshJobs;
  final Browser _browser;
  final void Function() _restartEngine;

  late final account = AccountStore(_send);
  late final bookmarks = BookmarkStore(_send);
  late final catalog = CatalogStore(_send);
  late final covers = CoverStore(_send);
  late final library = LibraryStore(_send);
  final playback = PlaybackStore();

  /// Refreshes that Android waits for.
  final _waiting = <Completer<bool>>[];
  final _waitingForLastPlayed = <Completer<PlaybackItem?>>[];
  final _waitingForCount = <Completer<UnsyncedCounted?>>[];
  final _settings = ValueNotifier(const Settings());
  final _lostPosition = ValueNotifier<PositionLost?>(null);
  final _explainsNotifications = ValueNotifier(false);
  final _canSaveProgress = ValueNotifier(true);
  final _failed = ValueNotifier<List<Command>>(const []);

  /// Whether the library can have another book when they are back.
  var _wasInStore = false;

  ValueListenable<Settings> get settings => _settings;

  /// False while the engine can't save where the listener is.
  ValueListenable<bool> get canSaveProgress => _canSaveProgress;

  /// What the listener did and couldn't be saved, such as a note, which is nowhere else.
  /// Without what they changed again since.
  ValueListenable<List<Command>> get failed => _failed;

  /// The book of which the listener has to choose where to continue.
  ValueListenable<PositionLost?> get lostPosition => _lostPosition;

  /// Whether the listener has to choose if they want notifications. Android only asks
  /// them after that, since it doesn't say what they are for.
  ValueListenable<bool> get explainsNotifications => _explainsNotifications;

  /// Asks for what is shown first.
  void start() {
    library.open();
    _attach();
    _browser.attach((redirect) => retry(() => catalog.finish(redirect)));
  }

  void _attach() {
    player.attach(
      _showPlayback,
      onSlept: (isbn, position) => _send(SaveSleepStop(isbn, position)),
      findLastPlayed: _findLastPlayed,
    );
    _jobs.attach(_handleJob);
    _refreshJobs.attach(_refreshInBackground);
  }

  Future<PlaybackItem?> _findLastPlayed() {
    final completer = Completer<PlaybackItem?>();
    _waitingForLastPlayed.add(completer);
    if (library.state.value is Failure) restart();
    _send(const FindLastPlayed());
    return completer.future;
  }

  /// What Libro.fm doesn't have, or null if that can't be found out.
  Future<UnsyncedCounted?> countUnsynced() {
    if (library.state.value is Failure) return Future.value();
    final completer = Completer<UnsyncedCounted?>();
    _waitingForCount.add(completer);
    _send(const CountUnsynced());
    return completer.future;
  }

  static void _answer<T>(List<Completer<T>> waiting, T answer) {
    for (final completer in waiting) {
      completer.complete(answer);
    }
    waiting.clear();
  }

  /// Returns whether to try again later.
  Future<bool> _refreshInBackground() {
    if (account.account.value is NoAccount) return Future.value(false);
    final completer = Completer<bool>();
    _waiting.add(completer);
    // A new engine refreshes by itself.
    library.state.value is Failure ? restart() : library.refresh();
    return completer.future;
  }

  void _endBackgroundRefresh({required bool retry}) => _answer(_waiting, retry);

  /// Someone looks at the app again.
  void resume() {
    library.refresh(onlyIfStale: !_wasInStore);
    _wasInStore = false;
    _send(const ResumeDownloads());
  }

  void _handleJob(Command command) {
    // Android can start a job long after the engine failed, with nobody there to
    // restart it. [restart] asks for the job again.
    if (command is DownloadJobStarted && library.state.value is Failure) {
      return restart();
    }
    _send(command);
  }

  /// Starts the engine again after it failed.
  void restart() {
    _restartEngine();
    // The new one finds out by itself.
    _canSaveProgress.value = true;
    library
      ..open()
      ..askAllAgain();
    bookmarks.books.askAllAgain();
    catalog.links.askAllAgain();
    covers.retry();
    // The new engine doesn't know what is playing, or about a job that is running.
    _attach();
  }

  /// Does something again after it failed, which can be because the engine stopped.
  void retry(void Function() action) {
    if (library.state.value is Failure) restart();
    action();
  }

  void repeatFailed() {
    final commands = _failed.value;
    forgetFailed();
    retry(() => commands.forEach(_send));
  }

  void forgetFailed() => _failed.value = const [];

  void _send(Command command) {
    if (_changedBy(command) case final changed?) _dropFailed(changed);
    _sendToEngine(command);
  }

  void _dropFailed(Object changed) {
    final others = [
      for (final command in _failed.value)
        if (_changedBy(command) != changed) command,
    ];
    if (others.length != _failed.value.length) _failed.value = others;
  }

  /// What a command changes for the listener, or null. Of two that change the same, only
  /// the later one counts.
  static Object? _changedBy(Command command) => switch (command) {
    DownloadBook(:final isbn) ||
    RemoveDownload(:final isbn) => ('download', isbn),
    SetFinished(:final isbn) => ('finished', isbn),
    SetArchived(:final isbn) => ('archived', isbn),
    SetSpeed(:final isbn) => ('speed', isbn),
    ChooseMatch(:final isbn) || ForgetMatch(:final isbn) => ('match', isbn),
    EditBookmark(:final id) || DeleteBookmark(:final id) => ('bookmark', id),
    ChangeSettings() => 'settings',
    SignOut() || RemoveAccount() => 'account',
    DisconnectCatalog() => 'catalog',
    _ => null,
  };

  /// The state of a book if it is in the player and can be played.
  PlaybackState? _loaded(String isbn) => switch (playback.state.value) {
    final state? when state.isbn == isbn && !state.hasFailed => state,
    _ => null,
  };

  /// Plays a downloaded book from where the listener was.
  void play(String isbn) {
    final state = _loaded(isbn);
    if (state != null) {
      final pause = clock.now().difference(state.time);
      if (pause < _shortPause || library.state.value is Failure) {
        playback.cancelStart();
        return player.resume();
      }
    }
    playback.start(isbn);
    _send(PlayBook(isbn));
  }

  /// Plays a downloaded book from a place that the listener chose.
  void playFrom(String isbn, Duration position) {
    if (_lostPosition.value?.isbn == isbn) _lostPosition.value = null;
    playback.start(isbn, from: position);
    _send(PlayBook(isbn, from: position));
  }

  /// Tries again to start the last book, from the same place.
  void startAgain() {
    final PlaybackStore(:starting, :startingFrom) = playback;
    if (starting == null) return;
    retry(
      () => startingFrom == null
          ? play(starting)
          : playFrom(starting, startingFrom),
    );
  }

  /// The listener doesn't want to choose now.
  void forgetLostPosition() => _lostPosition.value = null;

  void answerNotifications({required bool areWanted}) {
    _explainsNotifications.value = false;
    if (areWanted) _jobs.askForNotifications();
  }

  Future<void> _explainNotifications() async {
    if (await _jobs.shouldExplainNotifications()) {
      _explainsNotifications.value = true;
    }
  }

  void _play(PlaybackItem item) {
    if (!playback.isWanted(item.isbn)) return;
    playback
      ..endStart(item.isbn, null)
      ..prepare(item);
    final state = _loaded(item.isbn);
    if (state == null) return player.play(item);
    _moveTo(state, item.start);
    player.resume();
  }

  void _moveTo(PlaybackState state, Duration position) {
    if ((state.positionAt(clock.now()) - position).abs() > _almostSame) {
      player.seekTo(position);
    }
  }

  void nextChapter() {
    final (:index, position: _) = _chapter();
    if (index == null || index + 1 >= playback.chapters.length) return;
    player.seekTo(playback.chapters[index + 1].start);
  }

  /// Goes to the start of the chapter, or to the one before when it is there.
  void previousChapter() {
    final (:index, :position) = _chapter();
    if (index == null) return;
    final start = playback.chapters[index].start;
    player.seekTo(
      position - start > _chapterStart || index == 0
          ? start
          : playback.chapters[index - 1].start,
    );
  }

  ({int? index, Duration position}) _chapter() {
    final position =
        playback.state.value?.positionAt(clock.now()) ?? Duration.zero;
    return (index: chapterAt(playback.chapters, position), position: position);
  }

  /// The archived books whose downloads aren't needed. Not the one in the player, which
  /// would stop.
  List<String> get archivedDownloads => [
    for (final isbn in library.archivedDownloads.value)
      if (isbn != playback.state.value?.isbn) isbn,
  ];

  void removeDownload(String isbn) {
    if (playback.state.value?.isbn == isbn) player.stop();
    _send(RemoveDownload(isbn));
  }

  void removeAccount() {
    player.stop();
    _send(const RemoveAccount());
  }

  void changeSettings(Settings settings) => _send(ChangeSettings(settings));

  /// Sets how fast the book in the player is, now and the next time.
  void setSpeed(int speed) {
    final state = playback.state.value;
    if (state == null) return;
    playback.keepSpeed();
    player.setSpeed(speed);
    _send(SetSpeed(state.isbn, speed));
  }

  /// Saves where the player is now. Returns null if that isn't possible.
  Future<BookmarkView?> addBookmark() {
    final state = playback.state.value;
    if (state == null || library.state.value is Failure) return Future.value();
    return bookmarks.add(state.isbn, state.positionAt(clock.now()));
  }

  void skipBack() => _skip(-_settings.value.skipBack);
  void skipForward() => _skip(_settings.value.skipForward);

  void _skip(Duration by) {
    final state = playback.state.value;
    if (state == null) return;
    final position = state.positionAt(clock.now()) + by;
    player.seekTo(position.isNegative ? Duration.zero : position);
  }

  void _showPlayback(PlaybackState? state) {
    final before = playback.state.value;
    playback.show(state);
    if (state != null && !state.hasFailed) return _save(state);
    // The engine has to know that it doesn't play anymore.
    if (before != null && before.isPlaying && !before.hasFailed) {
      _save(before, hasStopped: true);
    }
  }

  void _save(PlaybackState state, {bool hasStopped = false}) => _send(
    SavePosition(
      state.isbn,
      position: state.position,
      fileDuration: state.duration,
      time: state.time,
      isPlaying: state.isPlaying && !hasStopped,
    ),
  );

  void handle(EngineEvent event) {
    switch (event) {
      case AccountChanged():
        account.show(event);
        switch (event.account) {
          case HasAccount(isSignedIn: true):
            _refreshJobs.schedule();
          case NoAccount():
            _refreshJobs.cancel();
            covers.clear();
            library.setFilter(LibraryStore.everything);
            bookmarks.books.askAllAgain();
            forgetFailed();
            _endBackgroundRefresh(retry: false);
          case HasAccount() || AccountUnknown():
            _refreshJobs.cancel();
        }
      case SignInFailed():
        account.failSignIn(event);
      case CatalogChanged():
        catalog.show(event);
      case CatalogCounted():
        catalog.showCount(event);
        // It can know a series by now.
        library
          ..groups.askAllAgain()
          ..details.askAllAgain();
      case StoreSearched(:final bookId, :final link):
        catalog.links.answer(bookId, link);
      case CatalogSearched():
        catalog.showSearch(event);
      case CatalogSignInReady(:final url):
        unawaited(_openCatalog(url));
      case CatalogConnectFailed(:final problem):
        catalog.fail(problem);
      case LibraryLoaded():
        library.show(event);
      case LibraryChanged():
        library.change(event);
      case WishlistChanged():
        library.changeWishlist(event);
      case BookChanged():
        library.showBook(event);
      case BookOpened():
        library.details.answer(event.details.isbn, event.details);
      case GroupOpened():
        library.groups.answer(event.group, event.view);
      case CoverReady():
        covers.show(event);
      case CoverFailed():
        covers.fail(event);
      case RefreshStarted():
        library.startRefresh();
      case RefreshEnded():
        library.endRefresh(event);
        final retry = switch (event.problem) {
          LoadProblem.unreachable || LoadProblem.failed => true,
          LoadProblem.signedOut || LoadProblem.refused || null => false,
        };
        if (retry) _refreshJobs.retryLater();
        // There is a network again.
        if (event.problem == null) covers.retry();
        _endBackgroundRefresh(retry: retry);
      case DownloadJobNeeded(:final isRequested):
        // The download doesn't wait for the answer.
        _jobs.schedule();
        // Not for those that go on by themselves when the app is opened.
        if (isRequested) unawaited(_explainNotifications());
      case DownloadJobProgress():
        _jobs.showProgress(event);
      case DownloadJobEnded():
        _jobs.end(event);
      case DownloadsLoaded():
        library.downloads.answer((), event);
      case PositionMoved(:final isbn, :final position, :final evenIfPlaying):
        final state = _loaded(isbn);
        if (state != null && (evenIfPlaying || !state.isPlaying)) {
          _moveTo(state, position);
        }
      case ProgressSaveChanged(:final isWorking):
        _canSaveProgress.value = isWorking;
      case PositionsNotSaved():
        _refreshJobs.retryLater();
      case UnsyncedCounted():
        _answer(_waitingForCount, event);
      case SettingsChanged(settings: final settings):
        _settings.value = settings;
        player.setSkips(back: settings.skipBack, forward: settings.skipForward);
        final speed = playback.state.value?.speed;
        if (playback.hasDefaultSpeed && speed != settings.speed) {
          player.setSpeed(settings.speed);
        }
      case BookmarkNotSaved():
        bookmarks.failToAdd(event.id);
      case BookmarksLoaded():
        bookmarks.show(event);
      case LastPlayedFound(:final item):
        if (item != null) playback.prepare(item);
        _answer(_waitingForLastPlayed, item);
      case AudioMissing(:final isbn):
        playback.endStart(isbn, StartProblem.audioMissing);
      case PositionLost(:final isbn):
        if (playback.starting == isbn) playback.cancelStart();
        // A headset can have started it.
        if (_loaded(isbn) case PlaybackState(isPlaying: true)) player.pause();
        // They are asked already.
        if (_lostPosition.value?.isbn != isbn) _lostPosition.value = event;
      case PlaybackReady(:final item):
        _play(item);
      case CommandFailed():
        _fail(event);
      case EngineFailed():
        library.fail(event);
        account.reset();
        catalog.stop(EngineProblem(event.reason));
        _jobs.abandon();
        bookmarks.fail(EngineProblem(event.reason));
        if (playback.starting case final isbn?) {
          playback.endStart(isbn, StartProblem.failed);
        }
        _endBackgroundRefresh(retry: true);
        _answer(_waitingForLastPlayed, null);
        _answer(_waitingForCount, null);
    }
  }

  /// Opens a page on top of the app. Returns false if there is no browser.
  Future<bool> openPage(String url) => _browser.open(url);

  /// The same for one of Libro.fm, where the listener can buy a book.
  Future<bool> openStore(String url) {
    _wasInStore = true;
    return openPage(url);
  }

  Future<void> _openCatalog(String url) async =>
      catalog.leave(isOpen: await _browser.open(url));

  void _fail(CommandFailed event) {
    final problem = EngineProblem(event.reason);
    switch (event.command) {
      case OpenLibrary(:final viewId):
        library.failToOpen(viewId, event.reason);
      case OpenBook(:final isbn):
        library.details.fail(isbn, problem);
      case OpenGroup(:final group):
        library.groups.fail(group, problem);
      case OpenDownloads():
        library.downloads.fail((), problem);
      case OpenBookmarks(:final isbn):
        bookmarks.books.fail(isbn, problem);
      case PlayBook(:final isbn):
        playback.endStart(isbn, StartProblem.failed);
      case AddBookmark(:final id):
        bookmarks.failToAdd(id);
      case SignIn():
        account.failSignIn(const SignInFailed(SignInProblem.failed));
      case ConnectCatalog() || FinishCatalogSignIn():
        catalog.fail(ConnectProblem.failed);
      case FindInStore(:final bookId):
        catalog.links.fail(bookId, problem);
      case SearchCatalog():
        catalog.failSearch();
      case FindLastPlayed():
        _answer(_waitingForLastPlayed, null);
      case CountUnsynced():
        _answer(_waitingForCount, null);
      case RefreshLibrary():
        library.endRefresh(
          RefreshEnded(LoadProblem.failed, updatedAt: library.updatedAt.value),
        );
        _endBackgroundRefresh(retry: true);
      case DownloadBook() ||
          RemoveDownload() ||
          SetFinished() ||
          SetArchived() ||
          SetSpeed() ||
          ChooseMatch() ||
          ForgetMatch() ||
          ChangeSettings() ||
          EditBookmark() ||
          DeleteBookmark() ||
          SignOut() ||
          RemoveAccount() ||
          DisconnectCatalog():
        _dropFailed(_changedBy(event.command)!);
        _failed.value = [..._failed.value, event.command];
      // Nobody waits for these. The engine tries again to save positions.
      case WantCovers() ||
          SavePosition() ||
          SaveSleepStop() ||
          ResumeDownloads() ||
          DownloadJobStarted() ||
          DownloadJobStopped():
        break;
    }
  }
}
