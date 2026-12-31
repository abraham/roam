import 'package:collection/collection.dart';

import 'json.dart';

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
