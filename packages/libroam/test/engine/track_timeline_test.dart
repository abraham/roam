import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/engine/track_timeline.dart';

void main() {
  const minute = Duration(minutes: 1);
  final timeline = TrackTimeline(const [minute, Duration.zero, minute]);

  for (final (time, track, offset) in const [
    (Duration.zero, 0, Duration.zero),
    (
      Duration(seconds: 59, milliseconds: 999),
      0,
      Duration(milliseconds: 59999),
    ),
    // A track without a length can't be listened to.
    (minute, 2, Duration.zero),
    // The file can be longer than its tracks.
    (Duration(minutes: 3), 2, Duration(minutes: 2)),
  ]) {
    test('converts $time and back', () {
      final position = timeline.toTrack(time);
      expect(position, (track: track, offset: offset));
      expect(timeline.toTime(position), time);
    });
  }

  test('has no time for a track that does not exist', () {
    expect(timeline.toTime((track: 3, offset: Duration.zero)), isNull);
  });

  test('has no time for a place that its track is too short for', () {
    expect(
      timeline.toTime((track: 0, offset: const Duration(minutes: 3))),
      isNull,
    );
    // But a track whose length isn't known has every place.
    const long = (track: 1, offset: Duration(minutes: 3));
    expect(timeline.toTime(long), const Duration(minutes: 4));
  });

  test('works without tracks', () {
    final timeline = TrackTimeline(const []);
    expect(timeline.toTime(timeline.toTrack(minute)), minute);
  });
}
