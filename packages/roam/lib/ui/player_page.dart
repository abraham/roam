import 'dart:math';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/model/book_view.dart';
import 'package:roam/model/chapter_view.dart';
import 'package:roam/model/playback.dart';
import 'package:roam/model/settings.dart';
import 'package:roam/ui/bookmarks_sheet.dart';
import 'package:roam/ui/chapters_sheet.dart';
import 'package:roam/ui/continue_card.dart';
import 'package:roam/ui/cover.dart';
import 'package:roam/ui/page_bar.dart';
import 'package:roam/ui/player_bar.dart';
import 'package:roam/ui/position_builder.dart';
import 'package:roam/ui/save_problem.dart';
import 'package:roam/ui/speed_sheet.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/theme.dart';
import 'package:roam/ui/time.dart';
import 'package:roam/ui/timer_sheet.dart';

/// Everything to control what is playing. Empty if that stops.
class PlayerPage extends StatelessWidget {
  const PlayerPage(this.store, {super.key});

  final AppStore store;

  /// What is there until a book that is continued has started, which can take a while.
  PlaybackState? _starting() {
    final isbn = store.playback.continuing.value;
    final book = isbn == null ? null : store.library.find(isbn)?.value;
    if (book == null) return null;
    return PlaybackState(
      isbn: book.isbn,
      title: book.title,
      isPlaying: false,
      position: Duration.zero,
      duration: null,
      time: clock.now(),
      speed: store.settings.value.speed,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      store.playback.state,
      store.playback.continuing,
    ]),
    builder: (context, _) {
      final state = store.playback.state.value ?? _starting();
      final book = state == null ? null : store.library.find(state.isbn);
      return ListenableBuilder(
        listenable: Listenable.merge([book]),
        builder: (context, _) => Scaffold(
          extendBodyBehindAppBar: true,
          appBar: PageBar(color: coverColor(book?.value.color)),
          body: state == null
              ? null
              : Builder(
                  builder: (context) => _content(context, state, book?.value),
                ),
        ),
      );
    },
  );

  Widget _content(BuildContext context, PlaybackState state, BookView? book) =>
      DecoratedBox(
        decoration: coverBackground(book?.color),
        child: CustomScrollView(
          slivers: [
            const PageStart(),
            SliverFillRemaining(
              hasScrollBody: false,
              child: SafeArea(
                top: false,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: maxContentWidth,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (book != null)
                            Center(
                              child: Cover(
                                store.covers,
                                book,
                                size: _coverSize(context),
                                heroTag: store.playback.continuing.value == null
                                    ? PlayerBar.coverTag
                                    : ContinueCard.coverTagOf(book.isbn),
                                movesWithPage: true,
                              ),
                            ),
                          const SizedBox(height: 32),
                          ..._text(context, state, book?.authors ?? ''),
                          SaveProblem(
                            store,
                            builder: (context, text) => DefaultTextStyle.merge(
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                              child: text,
                            ),
                          ),
                          _Started(store, child: _Place(store, state)),
                          const SizedBox(height: 16),
                          _buttons(state),
                          const SizedBox(height: 16),
                          _Started(
                            store,
                            child: PositionBuilder(
                              store.playback,
                              instead: state,
                              builder: (context, state, _) =>
                                  _more(context, state),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );

  /// Leaves space for the controls, also when the phone is held sideways.
  static double _coverSize(BuildContext context) {
    final Size(:width, :height) = MediaQuery.sizeOf(context);
    return min(width - 48, height * 0.38).clamp(0, 360);
  }

  List<Widget> _text(
    BuildContext context,
    PlaybackState state,
    String authors,
  ) {
    final ThemeData(:textTheme, colorScheme: colors) = Theme.of(context);
    return [
      Semantics(
        header: true,
        child: Text(
          state.title,
          style: textTheme.headlineSmallEmphasized,
          textAlign: TextAlign.center,
        ),
      ),
      if (authors.isNotEmpty)
        Text(
          authors,
          style: textTheme.titleMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
      if (state.hasFailed)
        DefaultTextStyle.merge(
          style: TextStyle(color: colors.error),
          child: const PlaybackFailed(),
        ),
    ];
  }

  Widget _buttons(PlaybackState state) => ValueListenableBuilder(
    valueListenable: store.settings,
    builder: (context, settings, _) => Row(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 16,
      children: [
        _Started(
          store,
          child: SkipButton(
            settings.skipBack,
            isForward: false,
            isLarge: true,
            onPressed: store.skipBack,
          ),
        ),
        PlayButton(store, state, size: ButtonSizeVariant.large),
        _Started(
          store,
          child: SkipButton(
            settings.skipForward,
            isForward: true,
            isLarge: true,
            onPressed: store.skipForward,
          ),
        ),
      ],
    ),
  );

  Widget _more(BuildContext context, PlaybackState state) {
    final hasTimer = state.timer != null;
    final left = state.timerAt(clock.now());
    final timer = switch (left) {
      final left? => formatTime(left),
      null when hasTimer => 'Chapter',
      null => 'Timer',
    };
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 4,
      children: [
        Tooltip(
          message: 'Speed',
          child: TextButton.icon(
            onPressed: () => openSpeed(
              context,
              speed: state.speed,
              text:
                  'Only for this book. The speed of the others is in the '
                  'settings.',
              onChanged: store.setSpeed,
            ),
            icon: const Icon(Icons.speed_rounded),
            label: Text(formatSpeed(state.speed)),
          ),
        ),
        Tooltip(
          message: 'Sleep timer',
          child: TextButton.icon(
            onPressed: () => openTimer(context, store),
            icon: Icon(
              hasTimer ? Icons.bedtime_rounded : Icons.bedtime_outlined,
            ),
            label: Text(timer),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.bookmark_add_outlined),
          tooltip: 'Add bookmark',
          onPressed: () => addBookmark(context, store),
        ),
        IconButton(
          icon: const Icon(Icons.bookmarks_outlined),
          tooltip: 'Bookmarks',
          onPressed: () => openBookmarks(context, store, state.isbn),
        ),
      ],
    );
  }
}

/// What can only be used once the book has started. Looks the same before that, since it
/// mostly takes a moment, and the button to play says so if it takes longer.
class _Started extends StatelessWidget {
  const _Started(this.store, {required this.child});

  final AppStore store;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isWaiting = store.playback.state.value == null;
    return IgnorePointer(
      ignoring: isWaiting,
      child: ExcludeFocus(
        excluding: isWaiting,
        child: ExcludeSemantics(excluding: isWaiting, child: child),
      ),
    );
  }
}

/// The chapter and its seek bar, which is for the whole book if that has no chapters.
class _Place extends StatefulWidget {
  const _Place(this.store, this.state);

  final AppStore store;
  final PlaybackState state;

  @override
  State<_Place> createState() => _PlaceState();
}

class _PlaceState extends State<_Place> {
  /// Where the listener drags to. The chapter stays the same until they let go, although
  /// its end is where the next one starts, and the book can go on in the meantime.
  ({int? chapter, Duration position})? _dragged;

  AppStore get _store => widget.store;
  bool get _isWaiting => _store.playback.state.value == null;

  @override
  void didUpdateWidget(_Place oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Another book has other chapters.
    if (oldWidget.state.isbn != widget.state.isbn) _dragged = null;
  }

  @override
  Widget build(BuildContext context) => PositionBuilder(
    _store.playback,
    instead: widget.state,
    builder: (context, state, position) {
      final chapters = _store.playback.chapters;
      final (:chapter, position: shown) =
          _dragged ??
          (chapter: chapterAt(chapters, position), position: position);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_isWaiting)
            // Most books have chapters, so nothing moves once they are there.
            const SizedBox(height: 64)
          else if (chapters.length > 1)
            _chapter(context, chapters, chapter ?? 0),
          const SizedBox(height: 16),
          _seekBar(context, state, chapter, shown),
        ],
      );
    },
  );

  /// The chapter that plays, between buttons for the ones next to it.
  Widget _chapter(
    BuildContext context,
    List<ChapterView> chapters,
    int index,
  ) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Row(
      children: [
        IconButton(
          icon: const Icon(Icons.skip_previous_rounded),
          tooltip: 'Previous chapter',
          onPressed: _store.previousChapter,
        ),
        Expanded(
          child: Tooltip(
            message: 'All chapters',
            child: TextButton(
              onPressed: () => openPlayingChapters(context, _store),
              child: Text(
                chapters[index].title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.skip_next_rounded),
          tooltip: 'Next chapter',
          onPressed: index + 1 < chapters.length ? _store.nextChapter : null,
        ),
      ],
    ),
  );

  Widget _seekBar(
    BuildContext context,
    PlaybackState state,
    int? chapter,
    Duration position,
  ) {
    final (:start, :end) = chapterRange(
      _store.playback.chapters,
      chapter,
      state.duration,
    );
    final played = position - start;
    final length = ((end ?? position) - start).inMilliseconds.toDouble();
    Duration at(double value) => start + Duration(milliseconds: value.round());
    return Column(
      children: [
        _SeekSteps(
          _store,
          position,
          state.duration,
          child: Slider(
            // The chapter isn't known while the book starts, so the bar is empty.
            max: _isWaiting ? 1 : length,
            value: played.inMilliseconds.toDouble().clamp(0, length),
            onChanged: state.duration == null && !_isWaiting
                ? null
                : (value) => setState(
                    () => _dragged = (chapter: chapter, position: at(value)),
                  ),
            onChangeEnd: (value) {
              _store.player.seekTo(at(value));
              setState(() => _dragged = null);
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          // The seek bar says the same to screen readers.
          child: ExcludeSemantics(
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [
                // As wide as there is space, so the times are at the ends.
                const SizedBox(width: double.infinity),
                Text(_isWaiting ? '' : formatTime(played)),
                if (end != null)
                  Text('-${formatTime(atSpeed(end - position, state.speed))}'),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Moves the seek bar as far as the skip buttons do with a screen reader or a
/// keyboard. A slider would move by 5%, which is half an hour in a long book.
class _SeekSteps extends StatelessWidget {
  const _SeekSteps(
    this.store,
    this.position,
    this.duration, {
    required this.child,
  });

  final AppStore store;
  final Duration position;
  final Duration? duration;
  final Widget child;

  /// As time in the chapter, which can be the one before or after.
  String _describe(Duration position) {
    final chapters = store.playback.chapters;
    final chapter = chapterAt(chapters, position);
    return describeTime(
      position - chapterRange(chapters, chapter, duration).start,
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = store.settings.value;
    final (:back, :forward) = (
      back: position - settings.skipBack,
      forward: position + settings.skipForward,
    );
    final end = duration ?? position;
    return Semantics(
      container: true,
      slider: true,
      label: store.playback.chapters.length > 1
          ? 'Position in the chapter'
          : 'Position',
      value: _describe(position),
      decreasedValue: _describe(back.isNegative ? Duration.zero : back),
      increasedValue: _describe(forward > end ? end : forward),
      onDecrease: store.skipBack,
      onIncrease: store.skipForward,
      child: ExcludeSemantics(
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowLeft): store.skipBack,
            const SingleActivator(LogicalKeyboardKey.arrowRight):
                store.skipForward,
          },
          child: Focus(
            child: Builder(
              builder: (context) => DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  color: Focus.of(context).hasPrimaryFocus
                      ? Theme.of(context).focusColor
                      : null,
                ),
                child: ExcludeFocus(child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
