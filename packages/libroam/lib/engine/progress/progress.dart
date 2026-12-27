import 'dart:io';

import 'package:libroam/engine/database/database.dart';
import 'package:libroam/engine/progress/track_timeline.dart';
import 'package:libroam/engine/report.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/model/playback.dart';

/// Where the listener is in each book.
final class Progress {
  Progress(
    this._emit, {
    required this._database,
    required this._folder,
    required this._onChanged,
    required this._onMissing,
  });

  final void Function(EngineEvent) _emit;
  final AppDatabase _database;
  final Directory _folder;

  /// Called with the ISBN of a book after its position changed.
  final void Function(String isbn) _onChanged;

  /// Called when the file of a book turned out to be gone.
  final void Function() _onMissing;

  /// The books whose [_compareDurations] was logged.
  final _compared = <String>{};

  void play(String isbn) {
    final book = _database.readBook(isbn);
    final name = book?.download?.file;
    if (book == null || name == null) return;
    final file = File('${_folder.path}/$name');
    if (!file.existsSync()) {
      _database.forgetDownload(isbn);
      return _onMissing();
    }
    _emit(
      PlaybackReady(
        PlaybackItem(
          isbn: isbn,
          title: book.title,
          authors: book.authors.join(', '),
          path: file.path,
          start: _start(isbn),
        ),
      ),
    );
  }

  Duration _start(String isbn) {
    final position = _database.readPosition(isbn);
    if (position == null) return Duration.zero;
    final timeline = TrackTimeline(_database.readTracks(isbn));
    return timeline.toTime(position) ?? Duration.zero;
  }

  void save(SavePosition command) {
    final SavePosition(:isbn, :position, :fileDuration, :time) = command;
    final timeline = TrackTimeline(_database.readTracks(isbn));
    _database.writePosition(isbn, timeline.toTrack(position), (
      time: position,
      duration: fileDuration,
      listenedAt: time,
    ));
    _onChanged(isbn);
    if (fileDuration != null && _compared.add(isbn)) {
      _compareDurations(fileDuration, timeline.total);
    }
  }

  /// Positions are only right for Libro.fm's own apps if the tracks add up to the
  /// file. That isn't documented, so this shows whether they do.
  static void _compareDurations(Duration file, Duration tracks) =>
      log('TIMELINE file $file, tracks $tracks, difference ${file - tracks}');
}
