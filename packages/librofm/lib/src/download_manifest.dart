import 'package:collection/collection.dart';

import 'json.dart';
import 'listening_position.dart';

/// Where to download the audio of a book, and what its tracks are.
final class DownloadManifest {
  const DownloadManifest({
    required this.parts,
    required this.tracks,
    this.expiresAt,
  });

  /// Either one M4B file, or zips that together contain an MP3 file for every
  /// track.
  final List<DownloadPart> parts;

  /// In playing order. Listening positions refer to these, also with an M4B file.
  final List<Track> tracks;

  /// When the links in [parts] stop working.
  final DateTime? expiresAt;

  /// How far a position can be beyond the end of its track, since files and tracks don't
  /// have exactly the same length.
  static const _tolerance = Duration(minutes: 1);

  /// The time since the start of the book, such as in an M4B file.
  ///
  /// Null if this audio doesn't have [position]: there is no such track, or it is more than
  /// a minute too short. Libro.fm can have replaced the audio since. Also null if the length
  /// of a track before it isn't known.
  Duration? timeOf(ListeningPosition position) {
    final ListeningPosition(:trackIndex, :offset) = position;
    if (trackIndex < 0 || trackIndex >= tracks.length) return null;
    final duration = tracks[trackIndex].duration;
    if (duration != null && offset > duration + _tolerance) return null;
    var start = Duration.zero;
    for (final track in tracks.take(trackIndex)) {
      final duration = track.duration;
      if (duration == null) return null;
      start += duration;
    }
    return start + offset;
  }

  /// The position at a [time] since the start of the book. The opposite of [timeOf].
  ///
  /// A time after the end is in the last track, since a file can be longer than its tracks.
  /// Null if there are no tracks, or if the length of one that is needed isn't known.
  ListeningPosition? positionAt(Duration time) {
    var offset = time.isNegative ? Duration.zero : time;
    for (final (index, Track(:duration)) in tracks.indexed) {
      final isLast = index == tracks.length - 1;
      if (isLast || duration != null && offset < duration) {
        return ListeningPosition(trackIndex: index, offset: offset);
      }
      if (duration == null) return null;
      offset -= duration;
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is DownloadManifest &&
      expiresAt == other.expiresAt &&
      const ListEquality<DownloadPart>().equals(parts, other.parts) &&
      const ListEquality<Track>().equals(tracks, other.tracks);

  @override
  int get hashCode => Object.hash(expiresAt, parts.length, tracks.length);

  @override
  String toString() =>
      'DownloadManifest(${parts.length} parts, ${tracks.length} tracks, '
      'expiresAt: $expiresAt)';
}

final class DownloadPart {
  const DownloadPart({required this.url, this.sizeInBytes});

  /// A signed link that works for a short time. Anyone who has it can use it,
  /// so don't log it, and don't send the access token along.
  final Uri url;
  final int? sizeInBytes;

  Object get _values => (url, sizeInBytes);

  @override
  bool operator ==(Object other) =>
      other is DownloadPart && _values == other._values;

  @override
  int get hashCode => _values.hashCode;

  /// Without [url], since this can end up in a log.
  @override
  String toString() => 'DownloadPart(sizeInBytes: $sizeInBytes)';
}

final class Track {
  const Track({required this.number, this.chapterTitle, this.duration});

  /// Counts from one, unlike [ListeningPosition.trackIndex].
  final int number;
  final String? chapterTitle;

  final Duration? duration;

  Object get _values => (number, chapterTitle, duration);

  @override
  bool operator ==(Object other) => other is Track && _values == other._values;

  @override
  int get hashCode => _values.hashCode;

  @override
  String toString() => 'Track($number, $chapterTitle, $duration)';
}

DownloadManifest parseDownloadManifest(Json json) => DownloadManifest(
  parts: List.unmodifiable([
    for (final part in json.objects('parts'))
      DownloadPart(
        url: part.secureUrl('url'),
        sizeInBytes: part.optionalInt('size_bytes'),
      ),
  ]),
  tracks: List.unmodifiable(
    <Track>[
      for (final track in json.objects('tracks'))
        Track(
          number: track.integer('number'),
          chapterTitle: track.optionalString('chapter_title'),
          duration: switch (track.optionalInt('length_msec')) {
            final milliseconds? => Duration(milliseconds: milliseconds),
            // Rounded.
            _ => track.optionalSeconds('length_sec'),
          },
        ),
    ]..sort((a, b) => a.number.compareTo(b.number)),
  ),
  expiresAt: json.optionalDate('expires_at'),
);
