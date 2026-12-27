import 'dart:async';

import 'package:libroam/jobs/download_jobs.dart';
import 'package:libroam/jobs/refresh_jobs.dart';
import 'package:libroam/model/account_state.dart';
import 'package:libroam/model/load_problem.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/model/playback.dart';
import 'package:libroam/model/remote_data.dart';
import 'package:libroam/playback/player.dart';
import 'package:libroam/ui/stores/account_store.dart';
import 'package:libroam/ui/stores/cover_store.dart';
import 'package:libroam/ui/stores/library_store.dart';
import 'package:libroam/ui/stores/playback_store.dart';

/// Everything that the UI shows.
///
/// Each store has one part of it, and knows nothing about the others. This tells
/// them what the engine sent, and passes messages between the engine and the
/// parts of Android that background isolates can't hear from.
final class AppStore {
  AppStore(
    this._send, {
    required this.player,
    required this._jobs,
    required this._refreshJobs,
    required this._restartEngine,
  }) : account = AccountStore(_send),
       covers = CoverStore(_send),
       library = LibraryStore(_send);

  /// How far the player's buttons go, also in `PlaybackService`.
  static const skipBack = Duration(seconds: 15);
  static const skipForward = Duration(seconds: 30);

  final void Function(Command) _send;
  final Player player;
  final DownloadJobs _jobs;
  final RefreshJobs _refreshJobs;
  final void Function() _restartEngine;

  final AccountStore account;
  final CoverStore covers;
  final LibraryStore library;
  final playback = PlaybackStore();

  /// Refreshes that Android waits for.
  final _waiting = <Completer<bool>>[];

  /// Asks for what is shown first.
  void start() {
    library.open();
    _attach();
  }

  void _attach() {
    player.attach(_showPlayback);
    _jobs.attach(_handleJob);
    _refreshJobs.attach(_refreshInBackground);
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

  void _endBackgroundRefresh({required bool retry}) {
    for (final completer in _waiting) {
      completer.complete(retry);
    }
    _waiting.clear();
  }

  /// Someone looks at the app again.
  void resume() => library.refresh(onlyIfStale: true);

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
    library.open();
    covers.retry();
    // The new engine doesn't know what is playing, or about a job that is running.
    _attach();
  }

  /// Plays a downloaded book from where the listener was.
  void play(String isbn) {
    if (playback.state.value
        case PlaybackState(isbn: final current, hasFailed: false)
        when current == isbn) {
      return player.resume();
    }
    _send(PlayBook(isbn));
  }

  void removeDownload(String isbn) {
    if (playback.state.value?.isbn == isbn) player.stop();
    _send(RemoveDownload(isbn));
  }

  void removeAccount() {
    player.stop();
    _send(const RemoveAccount());
  }

  void skip(Duration by) {
    final state = playback.state.value;
    if (state == null) return;
    final position = state.positionAt(DateTime.now()) + by;
    player.seekTo(position.isNegative ? Duration.zero : position);
  }

  void _showPlayback(PlaybackState? state) {
    playback.show(state);
    if (state == null || state.hasFailed) return;
    _send(
      SavePosition(
        state.isbn,
        position: state.position,
        fileDuration: state.duration,
        time: state.time,
      ),
    );
  }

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
            _endBackgroundRefresh(retry: false);
          case HasAccount() || AccountUnknown():
            _refreshJobs.cancel();
        }
      case SignInFailed():
        account.failSignIn(event);
      case LibraryLoaded():
        library.show(event);
      case BookChanged():
        library.showBook(event);
      case BookOpened():
        library.showDetails(event);
      case CoverReady():
        covers.show(event);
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
      case DownloadJobNeeded():
        _jobs.schedule();
      case DownloadJobProgress():
        _jobs.showProgress(event);
      case DownloadJobEnded():
        _jobs.end(event);
      case PlaybackReady(:final item):
        player.play(item);
      case EngineFailed():
        library.fail(event);
        account.reset();
        _jobs.abandon();
        _endBackgroundRefresh(retry: true);
    }
  }
}
