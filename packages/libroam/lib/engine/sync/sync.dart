import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:libroam/engine/accounts/accounts.dart';
import 'package:libroam/engine/database/database.dart';
import 'package:libroam/engine/report.dart';
import 'package:libroam/engine/track_timeline.dart';
import 'package:libroam/model/load_problem.dart';
import 'package:libroam/model/messages.dart';
import 'package:librofm/librofm.dart';

/// Keeps positions the same here and in Libro.fm, by its own rule: the latest
/// change wins.
///
/// Changes wait in the database until Libro.fm has them, so it doesn't matter when
/// there is a network.
final class PositionSync {
  PositionSync(
    this._emit, {
    required this._database,
    required this._accounts,
    required this._saveUnsaved,
    required this._onNotSaved,
    required this._onChanged,
  });

  /// How long an answer of Libro.fm is good enough to start playing.
  static const _fresh = Duration(minutes: 1);

  /// How long playing can be held up.
  static const _patience = Duration(seconds: 2);

  /// Someone who pauses often continues right away.
  static const _pause = Duration(seconds: 2);

  /// How often Libro.fm hears about a book that plays for hours.
  static const _whilePlaying = Duration(minutes: 5);

  final void Function(EngineEvent) _emit;
  final AppDatabase _database;
  final Accounts _accounts;

  /// Tries again to save what is only in memory, so it is compared too.
  final void Function() _saveUnsaved;

  /// Called with progress of Libro.fm that couldn't be saved. Returns the books where it
  /// is the latest.
  final Set<String> Function(Map<String, StoredProgress>) _onNotSaved;

  /// Called with the ISBN of a book after its position changed.
  final void Function(String isbn) _onChanged;

  /// The book that plays now. Its position never jumps to another one.
  String? playing;

  Timer? _timer;
  Future<LoadProblem?>? _pushing;
  Future<LoadProblem?>? _nextPush;
  DateTime? _pushedAt;

  /// When Libro.fm last said or didn't say where the listener is, by book.
  final _checked = <String, DateTime>{};

  /// Takes over what changed in Libro.fm, and decides which side is right about
  /// books that were played here before anyone asked Libro.fm.
  void reconcile(Map<String, BookState> states, {bool evenIfPlaying = false}) {
    _saveUnsaved();
    final replaced = <String, StoredProgress>{};
    final now = DateTime.now();
    for (final MapEntry(key: isbn, value: state) in states.entries) {
      if (isbn == playing && !evenIfPlaying) continue;
      _checked[isbn] = now;
      if (_compare(isbn, state) case final progress?) replaced[isbn] = progress;
    }
    if (replaced.isEmpty) return;
    var moved = replaced.keys.toSet();
    try {
      _database.replaceProgress(replaced);
    } catch (error, stack) {
      report(error, stack);
      moved = _onNotSaved(replaced);
    }
    for (final MapEntry(key: isbn, value: progress) in replaced.entries) {
      if (progress.time case final time? when moved.contains(isbn)) {
        _emit(PositionMoved(isbn, time, evenIfPlaying: evenIfPlaying));
      }
    }
  }

  /// What to have instead of the progress that is here, or null to keep it.
  StoredProgress? _compare(String isbn, BookState state) {
    final local = _database.readProgress(isbn);
    final changedAt = state.changedAt;
    if (local == null) {
      return changedAt == null ? null : _adopt(isbn, state, changedAt, null);
    }
    final isNewer = changedAt != null && changedAt.isAfter(local.changedAt);
    if (!local.isBeforeSync && isNewer) {
      return _adopt(isbn, state, changedAt, local);
    }
    // The listener only marked it here since, so what they heard elsewhere counts.
    final movedAt = local.movedAt;
    final hasMovedSince =
        movedAt == null ||
        !local.isBeforeSync && changedAt != null && changedAt.isAfter(movedAt);
    if (!local.isSynced && hasMovedSince) {
      return _keep(isbn, local, changedAt, heard: state);
    }
    if (!local.isBeforeSync) return null;
    // Never go back: the later one can be where someone only tried this app.
    return changedAt != null && _isAsFar(state, local)
        ? _adopt(isbn, state, changedAt, local)
        : _keep(isbn, local, changedAt);
  }

  static bool _isAsFar(BookState state, StoredProgress local) {
    if (state.isFinished) return true;
    final remote = state.position;
    if (remote == null) return false;
    final (:track, :offset) = local.position;
    return remote.trackIndex > track ||
        remote.trackIndex == track && remote.offset >= offset;
  }

  static DateTime _after(DateTime local, DateTime? remote) =>
      remote == null || local.isAfter(remote)
      ? local
      : remote.add(const Duration(milliseconds: 1));

  /// The progress of Libro.fm, but nothing that only exists here gets lost.
  StoredProgress _adopt(
    String isbn,
    BookState state,
    DateTime changedAt,
    StoredProgress? local,
  ) {
    // A book can be finished in Libro.fm without a position there.
    final keepsPosition =
        state.position == null && local != null && local.movedAt != null;
    final keepsFinished =
        local != null &&
        local.isBeforeSync &&
        local.isFinishNew &&
        local.isFinished &&
        !state.isFinished;
    final keepsHidden =
        local != null &&
        local.isBeforeSync &&
        local.wantsHidden != null &&
        local.wantsHidden != state.isHidden;
    final isSynced = !keepsPosition && !keepsFinished && !keepsHidden;
    final (:position, :time, :duration) = _place(isbn, state.position, local);
    final nextChange = isSynced ? changedAt : _after(changedAt, changedAt);
    return (
      position: position,
      time: time,
      duration: duration,
      listenedAt: state.listenedAt ?? local?.listenedAt ?? changedAt,
      changedAt: nextChange,
      isFinished: state.isFinished || keepsFinished,
      isSynced: isSynced,
      isBeforeSync: false,
      movedAt: keepsPosition
          ? nextChange
          : state.position == null
          ? null
          : changedAt,
      isFinishNew: keepsFinished,
      wantsHidden: keepsHidden ? local.wantsHidden : null,
    );
  }

  /// The progress that is here, which Libro.fm gets next. At the position of [heard]
  /// if there is one.
  StoredProgress _keep(
    String isbn,
    StoredProgress local,
    DateTime? changedAt, {
    BookState? heard,
  }) {
    final position = heard?.position;
    final place = _place(isbn, position, local);
    final nextChange = _after(local.changedAt, changedAt);
    return (
      position: place.position,
      time: place.time,
      duration: place.duration,
      listenedAt: position == null
          ? local.listenedAt
          : heard?.listenedAt ?? local.listenedAt,
      changedAt: nextChange,
      isFinished: local.isFinished,
      isSynced: false,
      isBeforeSync: false,
      movedAt: position != null
          ? changedAt
          : local.movedAt == null
          ? null
          : nextChange,
      isFinishNew: local.isFinishNew,
      wantsHidden: local.wantsHidden,
    );
  }

  ({StoredPosition position, Duration? time, Duration? duration}) _place(
    String isbn,
    ListeningPosition? remote,
    StoredProgress? local,
  ) {
    if (remote == null && local != null) {
      return (
        position: local.position,
        time: local.time,
        duration: local.duration,
      );
    }
    final position = (
      track: remote?.trackIndex ?? 0,
      offset: remote?.offset ?? Duration.zero,
    );
    final timeline = TrackTimeline.of(_database.readTracks(isbn));
    return (
      position: position,
      time: timeline?.toTime(position),
      duration: timeline?.total,
    );
  }

  /// Finds out where the listener was last, right before playing a book. Gives up
  /// soon, since what is here is good enough without a network.
  Future<void> check(String isbn) async {
    if (!_accounts.isSignedIn || isFresh(isbn)) return;
    _checked[isbn] = DateTime.now();
    final cancelToken = CancelToken();
    final timer = Timer(_patience, cancelToken.cancel);
    try {
      await _accounts.ask(
        (client) =>
            _ask(client, isbn, cancelToken: cancelToken, evenIfPlaying: true),
      );
    } catch (error, stack) {
      // Playing has to go on whatever happens.
      report(error, stack);
    } finally {
      timer.cancel();
    }
  }

  Future<void> _ask(
    LibroFmClient client,
    String isbn, {
    CancelToken? cancelToken,
    bool evenIfPlaying = false,
  }) async {
    final state = await client.bookState(isbn, cancelToken: cancelToken);
    _stopIfSignedOut(client);
    if (state == null) return;
    if (state.isHidden case final isHidden?) {
      try {
        _database.writeHidden(
          isbn,
          isHidden: isHidden,
          changedAt: state.changedAt,
        );
      } catch (error, stack) {
        // The position matters more.
        report(error, stack);
      }
    }
    reconcile({isbn: state}, evenIfPlaying: evenIfPlaying);
    _onChanged(isbn);
  }

  /// Someone else can have signed in since the request.
  void _stopIfSignedOut(LibroFmClient client) {
    if (!_accounts.isCurrent(client)) throw const LibroFmCancelledException();
  }

  /// The listener chose a place, which counts more than where they were.
  void trust(String isbn) => _checked[isbn] = DateTime.now();

  /// Whether Libro.fm was asked about a book a moment ago.
  bool isFresh(String isbn) {
    final checked = _checked[isbn];
    return checked != null && DateTime.now().difference(checked).abs() < _fresh;
  }

  /// Tells Libro.fm about a change soon, or in a while if the book still plays.
  void pushSoon() {
    if (playing != null) {
      final pushedAt = _pushedAt ??= DateTime.now();
      if (DateTime.now().difference(pushedAt).abs() < _whilePlaying) return;
      _pushedAt = DateTime.now();
      return unawaited(_pushOrRetry());
    }
    _timer?.cancel();
    _timer = Timer(_pause, () => unawaited(_pushOrRetry()));
  }

  Future<void> _pushOrRetry() async {
    switch (await push()) {
      case LoadProblem.unreachable || LoadProblem.failed:
        _emit(const PositionsNotSaved());
      case LoadProblem.signedOut || LoadProblem.refused || null:
        break;
    }
  }

  /// Tells Libro.fm about all changes. Returns why that didn't work, or null.
  Future<LoadProblem?> push() {
    final running = _pushing;
    if (running == null) {
      return _pushing = _push().whenComplete(() => _pushing = null);
    }
    // It doesn't know about the changes since it started.
    return _nextPush ??= running.then((_) {
      _nextPush = null;
      return push();
    });
  }

  Future<LoadProblem?> _push() async {
    try {
      final changes = _database.readUnsynced();
      if (changes.isEmpty) return null;
      return await _accounts.ask((client) async {
        final marked = {
          for (final change in changes)
            if (change.movedAt != change.changedAt) change.isbn,
        };
        if (marked.isEmpty) return _send(client, changes);
        // Sending an old position along could take the listener back.
        for (final isbn in marked) {
          await _ask(client, isbn);
        }
        await _send(client, [
          for (final change in _database.readUnsynced())
            if (change.movedAt == change.changedAt ||
                marked.contains(change.isbn))
              change,
        ]);
      });
    } catch (error, stack) {
      report(error, stack);
      return LoadProblem.failed;
    }
  }

  Future<void> _send(
    LibroFmClient client,
    List<UnsyncedProgress> changes,
  ) async {
    if (changes.isEmpty) return;
    final accepted = await client.syncPositions([
      for (final change in changes)
        PositionUpdate(
          isbn: change.isbn,
          position: ListeningPosition(
            trackIndex: change.position.track,
            offset: change.position.offset,
          ),
          listenedAt: change.listenedAt,
          changedAt: change.changedAt,
          isHidden: change.isHidden,
          isFinished: change.isFinished,
        ),
    ]);
    _stopIfSignedOut(client);
    _pushedAt = DateTime.now();
    for (final change in changes) {
      final (isbn, changedAt) = (change.isbn, change.changedAt);
      final isAccepted = accepted.contains(isbn);
      if (isAccepted) {
        _checked[isbn] = DateTime.now();
      } else {
        // Libro.fm has something newer, or doesn't have the book anymore.
        await _ask(client, isbn);
      }
      // Either way, there is no use in sending this again.
      _database.markSynced(
        isbn,
        changedAt,
        isHidden: isAccepted ? change.isHidden : null,
      );
    }
  }

  /// Stops what was going to happen, because the login is gone.
  void cancel() {
    _timer?.cancel();
    _checked.clear();
  }
}
