import 'dart:async';
import 'dart:io';

import 'package:libroam/engine/database/database.dart';
import 'package:libroam/engine/library/library.dart';
import 'package:libroam/engine/report.dart';
import 'package:libroam/engine/sync/sync.dart';
import 'package:libroam/engine/track_timeline.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/model/playback.dart';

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
    if (file == null) return;
    final progress = _database.readProgress(isbn);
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
    if (_library.lastPlayed case final isbn?) await _sync.check(isbn);
    // Another device can have finished it.
    final isbn = _library.lastPlayed;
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

  /// Null if the book isn't downloaded.
  File? _fileOf(String isbn) {
    final name = _database.readBook(isbn)?.download?.file;
    if (name == null) return null;
    final file = File('${_folder.path}/$name');
    if (file.existsSync()) return file;
    _database.forgetDownload(isbn);
    _library.resend();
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

  /// Null if the audio doesn't have the saved position anymore.
  Duration? _continue(String isbn) {
    final progress = _database.readProgress(isbn);
    if (progress == null) return Duration.zero;
    return _timelineOf(isbn).toTime(progress.position);
  }

  void save(SavePosition command) {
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

    final before = _database.readProgress(isbn);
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
      _write(
        isbn,
        timeline.toTrack(position),
        before,
        position: position,
        duration: fileDuration,
        time: time,
        isFinished: isFinished,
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
    final before = _database.readProgress(isbn);
    _held[isbn] = command;
    await _sync.check(isbn);
    final held = _held.remove(isbn)!;
    if (_continue(isbn) == null) return _askForPlace(isbn);
    if (_database.readProgress(isbn)?.position != before?.position) return;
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
    final before = _database.readProgress(isbn);
    _write(
      isbn,
      before?.position ?? (track: 0, offset: Duration.zero),
      before,
      position: before?.time,
      duration: before?.duration,
      time: DateTime.now(),
      hasMoved: false,
      isFinished: isFinished,
    );
    _sync.pushSoon();
  }

  void _write(
    String isbn,
    StoredPosition stored,
    StoredProgress? before, {
    required Duration? position,
    required Duration? duration,
    required DateTime time,
    required bool? isFinished,
    bool hasMoved = true,
  }) {
    // The clock can be behind the one of the device before. Libro.fm would ignore
    // this then.
    final changedAt = before == null || time.isAfter(before.changedAt)
        ? time
        : before.changedAt.add(const Duration(milliseconds: 1));
    _database.writeProgress(
      isbn,
      stored,
      time: position,
      duration: duration,
      listenedAt: time,
      changedAt: changedAt,
      hasMoved: hasMoved,
      isFinished: isFinished,
    );
    _library.update(isbn);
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
