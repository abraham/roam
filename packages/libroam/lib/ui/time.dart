/// Such as `1:02:03` or `2:03`.
String formatTime(Duration time) {
  String two(int number) => '$number'.padLeft(2, '0');
  final minutes = time.inMinutes % 60;
  final seconds = two(time.inSeconds % 60);
  return time.inHours > 0
      ? '${time.inHours}:${two(minutes)}:$seconds'
      : '$minutes:$seconds';
}

/// Such as `1 book` or `2 books`.
String formatCount(int number, String unit) =>
    '$number $unit${number == 1 ? '' : 's'}';

/// Such as `5 minutes ago`.
String formatAgo(Duration time) {
  if (time.inMinutes < 1) return 'just now';
  if (time.inHours < 1) return '${formatCount(time.inMinutes, 'minute')} ago';
  if (time.inDays < 1) return '${formatCount(time.inHours, 'hour')} ago';
  return '${formatCount(time.inDays, 'day')} ago';
}

/// The same as [formatTime] for screen readers, such as `1 hour 2 minutes`.
String describeTime(Duration time) => [
  if (time.inHours > 0) formatCount(time.inHours, 'hour'),
  formatCount(time.inMinutes % 60, 'minute'),
  if (time.inHours == 0) formatCount(time.inSeconds % 60, 'second'),
].join(' ');

/// Such as `1×` or `1.25×`, from percent.
String formatSpeed(int speed) {
  final hundredths = '${speed % 100}'.padLeft(2, '0');
  final decimals = hundredths.replaceFirst(RegExp(r'0+$'), '');
  return '${speed ~/ 100}${decimals.isEmpty ? '' : '.$decimals'}×';
}
