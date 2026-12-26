/// Such as `1:02:03` or `2:03`.
String formatTime(Duration time) {
  String two(int number) => '$number'.padLeft(2, '0');
  final minutes = time.inMinutes % 60;
  final seconds = two(time.inSeconds % 60);
  return time.inHours > 0
      ? '${time.inHours}:${two(minutes)}:$seconds'
      : '$minutes:$seconds';
}

/// The same for screen readers, such as `1 hours 2 minutes`.
String describeTime(Duration time) => time.inHours > 0
    ? '${time.inHours} hours ${time.inMinutes % 60} minutes'
    : '${time.inMinutes} minutes ${time.inSeconds % 60} seconds';
