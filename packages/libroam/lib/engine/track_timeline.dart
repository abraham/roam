import 'package:libroam/engine/database/database.dart';

/// Converts between time in one long file and Libro.fm's positions, which are a
/// track and the time since its start.
final class TrackTimeline {
  TrackTimeline(Iterable<Duration> tracks) {
    var start = Duration.zero;
    for (final duration in tracks) {
      _durations.add(duration);
      _starts.add(start);
      start += duration;
    }
    total = start;
  }

  /// Null for a book whose tracks aren't known, since it isn't downloaded.
  static TrackTimeline? of(List<StoredTrack> tracks) => tracks.isEmpty
      ? null
      : TrackTimeline([for (final track in tracks) track.duration]);

  /// How far a position can be beyond its track, since files and tracks don't have
  /// exactly the same length.
  static const _tolerance = Duration(minutes: 1);

  final _durations = <Duration>[];

  /// When each track starts.
  final _starts = <Duration>[];
  late final Duration total;

  /// A time beyond the end belongs to the last track, so it isn't lost when the
  /// file is longer than its tracks.
  StoredPosition toTrack(Duration time) {
    final track = _starts.lastIndexWhere((start) => start <= time);
    if (track < 0) return (track: 0, offset: time);
    return (track: track, offset: time - _starts[track]);
  }

  /// Null if there is no such track, or it is too short, so the position is one in
  /// other audio.
  Duration? toTime(StoredPosition position) {
    if (_starts.isEmpty && position.track == 0) return position.offset;
    if (position.track >= _starts.length) return null;
    final duration = _durations[position.track];
    // Zero means that the length isn't known.
    if (duration > Duration.zero && position.offset > duration + _tolerance) {
      return null;
    }
    return _starts[position.track] + position.offset;
  }
}
