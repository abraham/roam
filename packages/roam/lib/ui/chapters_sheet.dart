import 'dart:math';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/model/chapter_view.dart';
import 'package:roam/ui/sheet.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/theme.dart';
import 'package:roam/ui/time.dart';

void openChapters(
  BuildContext context,
  List<ChapterView> chapters, {
  required int? current,
  required void Function(Duration start) onChosen,
}) => openSideSheet(
  context,
  title: 'Chapters',
  builder: (context) =>
      ChapterList(chapters, current: current, onChosen: onChosen),
);

/// The chapters of the book in the player.
void openPlayingChapters(BuildContext context, AppStore store) {
  final state = store.playback.state.value;
  if (state == null) return;
  final chapters = store.playback.chapters;
  openChapters(
    context,
    chapters,
    current: chapterAt(chapters, state.positionAt(clock.now())),
    onChosen: (start) => store.playFrom(state.isbn, start),
  );
}

/// All chapters of a book, starting at the one that plays. Closes when one is
/// chosen.
class ChapterList extends StatelessWidget {
  const ChapterList(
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
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => _list(
      context,
      constraints.maxHeight / _rowHeight,
      // Next to the time, a title would have no space with large text.
      isNarrow: constraints.maxWidth < 300 * textScaleOf(context),
    ),
  );

  Widget _list(
    BuildContext context,
    double visibleRows, {
    required bool isNarrow,
  }) {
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
          itemBuilder: (context, index) =>
              _row(context, first - 1 - index, isNarrow: isNarrow),
        ),
        SliverList.builder(
          key: _currentKey,
          itemCount: chapters.length - first,
          itemBuilder: (context, index) =>
              _row(context, first + index, isNarrow: isNarrow),
        ),
        SliverPadding(padding: EdgeInsets.only(bottom: padding)),
      ],
    );
  }

  Widget _row(BuildContext context, int index, {required bool isNarrow}) {
    final ChapterView(:title, :start) = chapters[index];
    final isCurrent = index == current;
    final time = Text(formatTime(start));
    return ListTile(
      title: Text(title),
      subtitle: isNarrow ? time : null,
      trailing: isNarrow ? null : time,
      leading: Icon(isCurrent ? Icons.graphic_eq_rounded : null),
      selected: isCurrent,
      onTap: () {
        Navigator.of(context).pop();
        onChosen(start);
      },
    );
  }
}
