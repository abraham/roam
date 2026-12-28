/// Such as `10 h 31 min`, `31 min`, or `less than 1 min`.
String formatLength(Duration length) {
  final (hours, minutes) = (length.inHours, length.inMinutes % 60);
  return switch ((hours, minutes)) {
    (0, 0) => 'less than 1 min',
    (0, _) => '$minutes min',
    (_, 0) => '$hours h',
    _ => '$hours h $minutes min',
  };
}
