import 'package:roam/model/fold.dart';
import 'package:roam/model/group_view.dart';

/// Identifies a group, such as an author. Libro.fm has only names, which can be written in
/// several ways, such as `J.R.R. Tolkien` and `J. R. R. Tolkien`.
String groupKey(GroupKind kind, String name) {
  var words = fold(name);
  if (kind == GroupKind.series) {
    final short = words
        .replaceFirst(RegExp('^the '), '')
        .replaceFirst(RegExp(r' series$'), '');
    if (short.isNotEmpty) words = short;
  }
  final key = words.replaceAll(' ', '');
  // Such as a name that is only punctuation.
  return key.isEmpty ? name.trim().toLowerCase() : key;
}

/// Such as `Mistborn, book 1`.
String inSeries(String series, num? number) =>
    number == null ? series : '$series, book ${formatNumber(number)}';

/// The place in a series, such as 2 or 2.5. The database has every number as a real one.
String formatNumber(num number) =>
    number == number.roundToDouble() ? '${number.round()}' : '$number';
