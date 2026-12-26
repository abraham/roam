import 'package:libroam/jobs/download_jobs.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/model/playback.dart';
import 'package:libroam/model/remote_data.dart';
import 'package:libroam/playback/player.dart';
import 'package:libroam/ui/stores/account_store.dart';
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
    required this._restartEngine,
  }) : account = AccountStore(_send),
       library = LibraryStore(_send);

  /// How far the player's buttons go, also in `PlaybackService`.
  static const skipBack = Duration(seconds: 15);
  static const skipForward = Duration(seconds: 30);

  final void Function(Command) _send;
  final Player player;
  final DownloadJobs _jobs;
  final void Function() _restartEngine;

  final AccountStore account;
  final LibraryStore library;
  final playback = PlaybackStore();

  /// Asks for what is shown first.
  void start() {
    library.open();
    _attach();
  }

  void _attach() {
    player.attach(_showPlayback);
    _jobs.attach(_handleJob);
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
    library.open();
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

  void skip(Duration by) {
    final state = playback.state.value;
    if (state == null) return;
    final position = state.positionAt(DateTime.now()) + by;
    player.seekTo(position.isNegative ? Duration.zero : position);
  }

  void _showPlayback(PlaybackState state) {
    playback.show(state);
    if (state.hasFailed) return;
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
      case SignInFailed():
        account.failSignIn(event);
      case LibraryLoaded():
        library.show(event);
      case BookChanged():
        library.showBook(event);
      case RefreshStarted():
        library.startRefresh();
      case RefreshEnded():
        library.endRefresh(event);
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
    }
  }
}
