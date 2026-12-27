/// Such as `1:02:03` or `2:03`.
String formatTime(Duration time) {
  String two(int number) => '$number'.padLeft(2, '0');
  final minutes = time.inMinutes % 60;
  final seconds = two(time.inSeconds % 60);
  return time.inHours > 0
      ? '${time.inHours}:${two(minutes)}:$seconds'
      : '$minutes:$seconds';
}

/// Such as `5 minutes ago`.
String formatAgo(Duration time) {
  String count(int number, String unit) =>
      '$number $unit${number == 1 ? '' : 's'} ago';
  if (time.inMinutes < 1) return 'just now';
  if (time.inHours < 1) return count(time.inMinutes, 'minute');
  if (time.inDays < 1) return count(time.inHours, 'hour');
  return count(time.inDays, 'day');
}

/// The same as [formatTime] for screen readers, such as `1 hours 2 minutes`.
String describeTime(Duration time) => time.inHours > 0
    ? '${time.inHours} hours ${time.inMinutes % 60} minutes'
    : '${time.inMinutes} minutes ${time.inSeconds % 60} seconds';

/// Such as `1×` or `1.25×`, from percent.
String formatSpeed(int speed) {
  final hundredths = '${speed % 100}'.padLeft(2, '0');
  final decimals = hundredths.replaceFirst(RegExp(r'0+$'), '');
  return '${speed ~/ 100}${decimals.isEmpty ? '' : '.$decimals'}×';
}
