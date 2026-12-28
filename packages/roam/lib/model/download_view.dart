/// A download to manage. The library has the rest of the book.
final class DownloadView {
  const DownloadView({required this.isbn, required this.size});

  final String isbn;

  /// Such as `336 MB`, or null until the book is downloaded.
  final String? size;
}

/// The way Android shows sizes, such as `336 MB` or `1.2 GB`.
String formatSize(int bytes) {
  const units = ['B', 'kB', 'MB', 'GB', 'TB'];
  var size = bytes.toDouble();
  var unit = 0;
  while (size >= 999.5 && unit < units.length - 1) {
    size /= 1000;
    unit++;
  }
  // A decimal only where it makes a difference.
  final digits = unit >= 3 && size < 10 ? 1 : 0;
  return '${size.toStringAsFixed(digits)} ${units[unit]}';
}
