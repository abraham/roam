part of 'database.dart';

// How values are in a row.

StoredPosition _position(Row row) => (
  track: row['track'] as int,
  offset: Duration(milliseconds: row['offset_ms'] as int),
);

Duration? _duration(Object? milliseconds) =>
    milliseconds is int ? Duration(milliseconds: milliseconds) : null;

bool? _bool(Object? value) => value == null ? null : value == 1;

int? _int(bool? value) => switch (value) {
  true => 1,
  false => 0,
  null => null,
};

DateTime? _date(Object? milliseconds) => milliseconds is int
    ? DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true)
    : null;
