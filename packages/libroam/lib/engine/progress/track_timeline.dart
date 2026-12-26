import 'package:libroam/engine/database/database.dart';

/// Converts between time in one long file and Libro.fm's positions, which are a
/// track and the time since its start.
final class TrackTimeline {
  TrackTimeline(Iterable<Duration> tracks) {
    var start = Duration.zero;
    for (final duration in tracks) {
      _starts.add(start);
      start += duration;
    }
    total = start;
  }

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

  /// Null if there is no such track.
  Duration? toTime(StoredPosition position) {
    if (_starts.isEmpty && position.track == 0) return position.offset;
    if (position.track >= _starts.length) return null;
    return _starts[position.track] + position.offset;
  }
}
