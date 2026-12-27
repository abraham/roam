import 'dart:async';
import 'dart:io';

import 'package:libroam/engine/database/database.dart';
import 'package:libroam/engine/library/library.dart';
import 'package:libroam/engine/report.dart';
import 'package:libroam/engine/sync/sync.dart';
import 'package:libroam/engine/track_timeline.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/model/playback.dart';

/// The listener moved in a book.
typedef _Move = ({
  StoredPosition position,

  /// The position and the length of the whole book.
  Duration time,
  Duration? duration,
  DateTime at,

  /// Null if that didn't change.
  bool? isFinished,
});

/// The listener marked a book as finished or archived it, wherever they are in it. Null
/// for what they didn't change.
typedef _Mark = ({bool? isFinished, bool? isArchived, DateTime at});

/// What couldn't be saved about a book.
typedef _Unsaved = ({
  /// From another device. What the listener did here comes after it.
  StoredProgress? received,
  _Move? move,
  _Mark? mark,

  /// When the progress in the database had changed, to notice if another device
  /// changes it.
  DateTime? after,
});

/// Where the listener is in each book.
final class Progress {
  Progress(
    this._emit, {
    required this._database,
    required this._library,
    required this._sync,
    required this._folder,
    required this._coverPathOf,
  });

  /// How often to try again to save what couldn't be saved.
  static const _retryInterval = Duration(seconds: 5);

  /// Less than this is left of a finished book.
  static const _end = Duration(seconds: 1);

  /// Moving less than this isn't listening.
  static const _still = Duration(milliseconds: 500);

  /// A finished book starts over with less than this left, which are the credits.
  /// In the middle, it could have been marked by mistake.
  static const _credits = Duration(minutes: 5);

  /// A finished book that is played again for this long isn't finished anymore.
  static const _again = Duration(minutes: 1);

  final void Function(EngineEvent) _emit;
  final AppDatabase _database;
  final Library _library;
  final PositionSync _sync;
  final Directory _folder;

  /// The file of a cover, if it is there.
  final String? Function(String url) _coverPathOf;

  /// Counts the requests to play, since only the last one matters.
  var _requests = 0;

  /// Finished books that are played again, and when that started.
  final _replayed = <String, Duration>{};

  /// The books that started to play while Libro.fm is still asked about them, and
  /// the last thing that the player said about each since.
  final _held = <String, SavePosition>{};

  /// The books that play from a place that replaces one that the audio doesn't have.
  final _chosen = <String>{};

  /// What couldn't be saved, such as because the storage is full. Only here, so it is
  /// lost if the app stops before that works again.
  final _unsaved = <String, _Unsaved>{};
  Timer? _retryTimer;
  var _canSave = true;

  /// The books whose [_compareDurations] was logged.
  final _compared = <String>{};

  /// Continues where the listener was on any device, unless they chose a place.
  Future<void> play(PlayBook command) async {
    final PlayBook(:isbn, :from) = command;
    final request = ++_requests;
    from == null ? await _sync.check(isbn) : _sync.trust(isbn);
    // They tapped another book in the meantime.
    if (request != _requests) return;

    final file = _fileOf(isbn);
    if (file == null) return _emit(AudioMissing(isbn));
    final progress = _read(isbn);
    final isFinished = progress?.isFinished ?? false;
    final chosen =
        from ?? (isFinished && _isAtCredits(progress!) ? Duration.zero : null);
    final start = chosen ?? _continue(isbn);
    if (start == null) return _askForPlace(isbn);
    if (chosen != null) _chosen.add(isbn);
    if (isFinished) _replayed[isbn] = start;
    _emit(PlaybackReady(_item(isbn, file, start)));
  }

  void _askForPlace(String isbn) =>
      _emit(PositionLost(isbn, _library.chaptersOf(isbn)));

  /// Also if the place isn't known, since there is nothing to lose then.
  static bool _isAtCredits(StoredProgress progress) {
    final StoredProgress(:time, :duration) = progress;
    if (time == null || duration == null) return true;
    final left = duration - time;
    return left < _credits && left < duration * 0.1;
  }

  /// What to continue with when Android asks.
  Future<void> findLastPlayed() async {
    if (_lastPlayed case final isbn?) await _sync.check(isbn);
    // Another device can have finished it.
    final isbn = _lastPlayed;
    final file = isbn == null ? null : _fileOf(isbn);
    final start = isbn == null ? null : _continue(isbn);
    _emit(
      LastPlayedFound(
        isbn == null || file == null || start == null
            ? null
            : _item(isbn, file, start),
      ),
    );
  }

  /// Of all books if some isn't saved, since the library doesn't know about that.
  String? get _lastPlayed {
    if (_unsaved.isEmpty) return _library.lastPlayed;
    final started = [
      for (final book in _database.readBooks())
        if (book.download?.file != null)
          if (!(_unsaved[book.isbn]?.mark?.isArchived ?? book.isArchived))
            if (_read(book.isbn) case final progress?
                when !progress.isFinished && _hasStarted(progress))
              (isbn: book.isbn, at: progress.listenedAt),
    ];
    if (started.isEmpty) return null;
    return started.reduce((a, b) => a.at.isAfter(b.at) ? a : b).isbn;
  }

  static bool _hasStarted(StoredProgress progress) => switch (progress.time) {
    final time? => time > _still,
    null => progress.position != (track: 0, offset: Duration.zero),
  };

  /// Null if the book isn't downloaded.
  File? _fileOf(String isbn) {
    final name = _database.readBook(isbn)?.download?.file;
    if (name == null) return null;
    final file = File('${_folder.path}/$name');
    if (file.existsSync()) return file;
    _database.forgetDownload(isbn);
    _library.sendChanges();
    return null;
  }

  PlaybackItem _item(String isbn, File file, Duration start) {
    final book = _database.readBook(isbn)!;
    return PlaybackItem(
      isbn: isbn,
      title: book.title,
      authors: book.authors.join(', '),
      path: file.path,
      start: start,
      speed: book.speed,
      hasOwnSpeed: book.hasOwnSpeed,
      coverPath: switch (book.coverUrl) {
        final url? => _coverPathOf(url),
        null => null,
      },
      chapters: _library.chaptersOf(isbn),
    );
  }

  TrackTimeline _timelineOf(String isbn) => TrackTimeline([
    for (final track in _database.readTracks(isbn)) track.duration,
  ]);

  /// Where the listener is, also if that couldn't be saved.
  StoredProgress? _read(String isbn) {
    final unsaved = _unsaved[isbn];
    final saved = unsaved?.received ?? _database.readProgress(isbn);
    final move = unsaved?.move;
    final mark = unsaved?.mark;
    final at = mark?.at ?? move?.at;
    if (at == null) return saved;
    return (
      position:
          move?.position ??
          saved?.position ??
          (track: 0, offset: Duration.zero),
      time: move == null ? saved?.time : move.time,
      duration: move == null ? saved?.duration : move.duration,
      listenedAt: move?.at ?? saved?.listenedAt ?? at,
      changedAt: at,
      isFinished:
          mark?.isFinished ?? move?.isFinished ?? saved?.isFinished ?? false,
      isSynced: false,
      isBeforeSync: saved?.isBeforeSync ?? false,
      movedAt: move?.at ?? saved?.movedAt,
      isFinishNew: true,
      wantsHidden: mark?.isArchived ?? saved?.wantsHidden,
    );
  }

  /// Null if the audio doesn't have the saved position anymore.
  Duration? _continue(String isbn) {
    if (_unsaved[isbn]?.move case final move?) return move.time;
    final progress = _read(isbn);
    if (progress == null) return Duration.zero;
    return _timelineOf(isbn).toTime(progress.position);
  }

  void save(SavePosition command) {
    try {
      _save(command);
      _checkUnsaved();
    } catch (error, stack) {
      report(error, stack);
      _setCanSave(false);
    }
  }

  void _save(SavePosition command) {
    final SavePosition(:isbn, :position, :fileDuration, :time, :isPlaying) =
        command;
    final starts = isPlaying && _sync.playing != isbn;
    _sync.playing = isPlaying ? isbn : null;
    if (_held.containsKey(isbn)) {
      _held[isbn] = command;
      return;
    }
    // It can be the last thing the player says after the download was removed, and
    // nothing can tell which track it is about then.
    if (_database.readBook(isbn)?.download?.file == null) return;

    final before = _read(isbn);
    // The place has a time if it was saved here, or is in this audio.
    final isLost =
        before != null && before.time == null && _continue(isbn) == null;
    if (isLost && !_chosen.contains(isbn)) {
      // Saving would replace the position of the audio on another device.
      if (starts) _askForPlace(isbn);
      return;
    }

    final isAtEnd = fileDuration != null && fileDuration - position < _end;
    final isFinished = _finishedBy(isbn, position, before, isAtEnd: isAtEnd);
    final hasMoved = before == null
        ? position > _still
        : before.time == null || (position - before.time!).abs() > _still;
    // Such as from a headset, without asking for the book here first.
    if (starts && !hasMoved && !_sync.isFresh(isbn)) {
      return unawaited(_catchUp(command));
    }
    // Opening a book isn't listening to it. Saving that would replace what the
    // listener did on another device since.
    if (hasMoved || isFinished != null) {
      _chosen.remove(isbn);
      final timeline = _timelineOf(isbn);
      _change(
        isbn,
        move: (
          position: timeline.toTrack(position),
          time: position,
          duration: fileDuration,
          at: time,
          isFinished: isFinished,
        ),
      );
      if (fileDuration != null && _compared.add(isbn)) {
        _compareDurations(fileDuration, timeline.total);
      }
    }
    _sync.pushSoon();
  }

  /// Goes to where another device was since, before anything is saved here.
  Future<void> _catchUp(SavePosition command) async {
    final isbn = command.isbn;
    final before = _read(isbn);
    _held[isbn] = command;
    await _sync.check(isbn);
    final held = _held.remove(isbn)!;
    if (_continue(isbn) == null) return _askForPlace(isbn);
    if (_read(isbn)?.position != before?.position) return;
    // Another book can play by now.
    final playing = _sync.playing;
    save(held);
    _sync.playing = playing;
  }

  /// Null if that doesn't change.
  bool? _finishedBy(
    String isbn,
    Duration position,
    StoredProgress? before, {
    required bool isAtEnd,
  }) {
    final wasFinished = before?.isFinished ?? false;
    if (isAtEnd) {
      _replayed.remove(isbn);
      return wasFinished ? null : true;
    }
    // The player starts over by itself if the book is still loaded.
    final last = before?.time;
    if (wasFinished && last != null && last - position > _again) {
      _replayed.putIfAbsent(isbn, () => position);
    }
    final start = _replayed[isbn];
    if (start == null || (position - start).abs() < _again) return null;
    _replayed.remove(isbn);
    return wasFinished ? false : null;
  }

  void setFinished(String isbn, {required bool isFinished}) {
    _replayed.remove(isbn);
    _change(
      isbn,
      mark: (isFinished: isFinished, isArchived: null, at: DateTime.now()),
    );
    _sync.pushSoon();
  }

  void setArchived(String isbn, {required bool isArchived}) {
    _change(
      isbn,
      mark: (isFinished: null, isArchived: isArchived, at: DateTime.now()),
    );
    _sync.pushSoon();
  }

  static _Mark? _merge(_Mark? before, _Mark? mark, _Move? move) {
    if (before == null) return mark;
    final (:isFinished, :isArchived, :at) = before;
    if (mark != null) {
      return (
        isFinished: mark.isFinished ?? isFinished,
        isArchived: mark.isArchived ?? isArchived,
        at: mark.at,
      );
    }
    // Getting to the end, or playing it again, is what the listener did last.
    if (move?.isFinished == null) return before;
    return isArchived == null
        ? null
        : (isFinished: null, isArchived: isArchived, at: at);
  }

  /// Saves a change, or keeps it to try again.
  void _change(String isbn, {_Move? move, _Mark? mark}) {
    final before = _unsaved[isbn];
    _keep(isbn, (
      received: before?.received,
      move: move == null
          ? before?.move
          : (
              position: move.position,
              time: move.time,
              duration: move.duration,
              at: move.at,
              isFinished: move.isFinished ?? before?.move?.isFinished,
            ),
      mark: _merge(before?.mark, mark, move),
      after: before == null
          ? _database.readProgress(isbn)?.changedAt
          : before.after,
    ));
  }

  /// Takes what another device did, since it couldn't be saved. Returns the books in
  /// which the listener did nothing later.
  Set<String> receive(Map<String, StoredProgress> all) {
    final latest = <String>{};
    for (final MapEntry(key: isbn, value: received) in all.entries) {
      final before = _unsaved[isbn];
      // Heard already, so what the listener did since came after it.
      if (before?.received?.changedAt == received.changedAt) continue;
      final move = before?.move;
      final mark = before?.mark;
      final isMoveLater = move != null && move.at.isAfter(received.changedAt);
      if (!isMoveLater) latest.add(isbn);
      _keep(isbn, (
        received: received,
        move: isMoveLater ? move : null,
        mark: mark != null && mark.at.isAfter(received.changedAt) ? mark : null,
        after: before == null
            ? _database.readProgress(isbn)?.changedAt
            : before.after,
      ));
    }
    return latest;
  }

  void _keep(String isbn, _Unsaved unsaved) {
    _unsaved[isbn] = unsaved;
    if (_trySave(isbn)) return _checkUnsaved();
    _retryTimer ??= Timer.periodic(_retryInterval, (_) => saveUnsaved());
    _setCanSave(false);
  }

  /// Saves what isn't saved yet. Has to be called before anything is compared with the
  /// database.
  void saveUnsaved() {
    if (_unsaved.isEmpty) return;
    final saved = [..._unsaved.keys].where(_trySave).toList();
    // Libro.fm would get the same as before otherwise.
    if (saved.isEmpty) return;
    _checkUnsaved();
    _sync.pushSoon();
  }

  /// How many places Libro.fm doesn't have.
  int countUnsynced() =>
      _database.countUnsynced() +
      _unsaved.entries
          .where(
            (entry) =>
                (entry.value.move != null || entry.value.mark != null) &&
                (_database.readProgress(entry.key)?.isSynced ?? true),
          )
          .length;

  /// Leaves out what is older than a change of another device since.
  bool _trySave(String isbn) {
    final (:received, :move, :mark, :after) = _unsaved[isbn]!;
    try {
      final saved = _database.readProgress(isbn)?.changedAt;
      bool isOutdated(DateTime at) =>
          saved != null && saved != after && saved.isAfter(at);
      final latestMove = move == null || isOutdated(move.at) ? null : move;
      final latestMark = mark == null || isOutdated(mark.at) ? null : mark;
      if (received != null && !isOutdated(received.changedAt)) {
        _database.replaceProgress({isbn: received});
      }
      if (latestMove case final move?) {
        // In case that only this fails.
        _unsaved[isbn] = (
          received: null,
          move: move,
          mark: latestMark,
          after: _database.readProgress(isbn)?.changedAt,
        );
        _store(
          isbn,
          position: move.position,
          time: move.time,
          duration: move.duration,
          at: move.at,
          isFinished: move.isFinished,
        );
      }
      if (latestMark != null) {
        final progress = _database.readProgress(isbn);
        _unsaved[isbn] = (
          received: null,
          move: null,
          mark: latestMark,
          after: progress?.changedAt,
        );
        _store(
          isbn,
          position: progress?.position ?? (track: 0, offset: Duration.zero),
          time: progress?.time,
          duration: progress?.duration,
          at: latestMark.at,
          isFinished: latestMark.isFinished,
          isArchived: latestMark.isArchived,
          hasMoved: false,
        );
      }
    } catch (error, stack) {
      report(error, stack);
      return false;
    }
    _unsaved.remove(isbn);
    // Marking a book can change which one to continue with.
    mark == null ? _library.updateListened(isbn) : _library.sendChanges();
    return true;
  }

  void _store(
    String isbn, {
    required StoredPosition position,
    required Duration? time,
    required Duration? duration,
    required DateTime at,
    required bool? isFinished,
    bool? isArchived,
    bool hasMoved = true,
  }) {
    final before = _database.readProgress(isbn);
    _database.writeProgress(
      isbn,
      position,
      time: time,
      duration: duration,
      // Marking a book isn't listening to it.
      listenedAt: hasMoved || before == null ? at : before.listenedAt,
      // The clock can be behind the one of the device before. Libro.fm would ignore
      // this then.
      changedAt: before == null || at.isAfter(before.changedAt)
          ? at
          : before.changedAt.add(const Duration(milliseconds: 1)),
      hasMoved: hasMoved,
      isFinished: isFinished,
      isHidden: isArchived,
    );
  }

  void _checkUnsaved() {
    if (_unsaved.isNotEmpty) return;
    _retryTimer?.cancel();
    _retryTimer = null;
    _setCanSave(true);
  }

  void _setCanSave(bool canSave) {
    if (_canSave == canSave) return;
    _canSave = canSave;
    _emit(ProgressSaveChanged(isWorking: canSave));
  }

  /// The tracks of a book are known now, so its position can be shown.
  void locate(String isbn) {
    final progress = _database.readProgress(isbn);
    if (progress == null) return;
    final timeline = _timelineOf(isbn);
    _database.writeTime(
      isbn,
      timeline.toTime(progress.position),
      timeline.total,
    );
  }

  /// Positions are only right for Libro.fm's own apps if the tracks add up to the
  /// file. That isn't documented, so this shows whether they do.
  static void _compareDurations(Duration file, Duration tracks) =>
      log('TIMELINE file $file, tracks $tracks, difference ${file - tracks}');
}
