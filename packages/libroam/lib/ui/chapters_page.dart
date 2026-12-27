import 'dart:async';
import 'dart:math';

import 'package:libroam/model/chapter_view.dart';
import 'package:libroam/ui/time.dart';
import 'package:material_ui/material_ui.dart';

void openChapters(
  BuildContext context,
  List<ChapterView> chapters, {
  required int? current,
  required void Function(Duration start) onChosen,
}) => unawaited(
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (context) =>
          ChaptersPage(chapters, current: current, onChosen: onChosen),
    ),
  ),
);

/// All chapters of a book, starting at the one that plays. Closes when one is
/// chosen.
class ChaptersPage extends StatelessWidget {
  const ChaptersPage(
    this.chapters, {
    required this.current,
    required this.onChosen,
    super.key,
  });

  final List<ChapterView> chapters;
  final int? current;
  final void Function(Duration start) onChosen;

  static const _currentKey = ValueKey('current');

  /// Of a chapter whose title fits on a line.
  static const _rowHeight = 56.0;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Chapters')),
    body: LayoutBuilder(
      builder: (context, constraints) =>
          _list(context, constraints.maxHeight / _rowHeight),
    ),
  );

  Widget _list(BuildContext context, double visibleRows) {
    final first = current ?? 0;
    final padding = MediaQuery.paddingOf(context).bottom;
    final rest = chapters.length - first + padding / _rowHeight;
    return CustomScrollView(
      // The list grows in both directions from here, so it starts at the right
      // place without knowing how high each row is.
      center: _currentKey,
      // Shows some rows before it, but never space where there are none.
      anchor: min(
        first / visibleRows,
        max(0.2, 1 - rest / visibleRows),
      ).clamp(0, 1),
      slivers: [
        SliverList.builder(
          itemCount: first,
          itemBuilder: (context, index) => _row(context, first - 1 - index),
        ),
        SliverList.builder(
          key: _currentKey,
          itemCount: chapters.length - first,
          itemBuilder: (context, index) => _row(context, first + index),
        ),
        SliverPadding(padding: EdgeInsets.only(bottom: padding)),
      ],
    );
  }

  Widget _row(BuildContext context, int index) {
    final ChapterView(:title, :start) = chapters[index];
    final isCurrent = index == current;
    return ListTile(
      title: Text(title),
      trailing: Text(formatTime(start)),
      leading: Icon(isCurrent ? Icons.graphic_eq_rounded : null),
      selected: isCurrent,
      onTap: () {
        Navigator.of(context).pop();
        onChosen(start);
      },
    );
  }
}
