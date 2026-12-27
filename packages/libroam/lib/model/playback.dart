import 'package:libroam/model/chapter_view.dart';

/// A book that is ready to play.
final class PlaybackItem {
  const PlaybackItem({
    required this.isbn,
    required this.title,
    required this.authors,
    required this.path,
    required this.start,
    this.coverPath,
    this.chapters = const [],
  });

  final String isbn;
  final String title;
  final String authors;

  /// Of the audio file.
  final String path;

  /// Where to continue, as time in the file.
  final Duration start;

  /// Of the file of its cover, for the controls of Android.
  final String? coverPath;
  final List<ChapterView> chapters;
}

/// What the player was doing at one moment.
final class PlaybackState {
  const PlaybackState({
    required this.isbn,
    required this.title,
    required this.isPlaying,
    required this.position,
    required this.duration,
    required this.time,
    this.hasFailed = false,
  });

  final String isbn;
  final String title;
  final bool isPlaying;

  /// Time in the file, at [time].
  final Duration position;

  /// Of the file. Null until the player has read it.
  final Duration? duration;
  final DateTime time;
  final bool hasFailed;

  /// Where it is by [now], since the player doesn't say so all the time.
  Duration positionAt(DateTime now) {
    if (!isPlaying) return position;
    final elapsed = now.difference(time);
    final current = position + (elapsed.isNegative ? Duration.zero : elapsed);
    return switch (duration) {
      final duration? when current > duration => duration,
      _ => current,
    };
  }
}
