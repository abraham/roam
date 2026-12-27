import 'package:libroam/model/chapter_view.dart';

/// A book that is ready to play.
final class PlaybackItem {
  const PlaybackItem({
    required this.isbn,
    required this.title,
    required this.authors,
    required this.path,
    required this.start,
    this.speed = 100,
    this.hasOwnSpeed = false,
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

  /// In percent.
  final int speed;

  /// Whether the listener chose the speed for this book, instead of for all.
  final bool hasOwnSpeed;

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
    this.speed = 100,
    this.timer,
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

  /// In percent.
  final int speed;

  /// Null if the player doesn't pause by itself.
  final SleepTimer? timer;
  final bool hasFailed;

  /// Where it is by [now], since the player doesn't say so all the time.
  Duration positionAt(DateTime now) {
    final current = position + _elapsed(now) * (speed / 100);
    return switch (duration) {
      final duration? when current > duration => duration,
      _ => current,
    };
  }

  /// What is left of [timer] by [now], or null if it waits for the chapter to end.
  Duration? timerAt(DateTime now) {
    final left = timer?.left;
    if (left == null) return null;
    final current = left - _elapsed(now);
    return current.isNegative ? Duration.zero : current;
  }

  /// How long it has played since [time].
  Duration _elapsed(DateTime now) {
    final elapsed = now.difference(time);
    return !isPlaying || elapsed.isNegative ? Duration.zero : elapsed;
  }
}

/// Pauses the player.
final class SleepTimer {
  const SleepTimer(this.left);

  /// How much longer to play, or null to stop where the chapter ends.
  final Duration? left;
}
