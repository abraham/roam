import 'dart:math';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/chapter_view.dart';
import 'package:libroam/model/playback.dart';
import 'package:libroam/model/settings.dart';
import 'package:libroam/ui/bookmarks_page.dart';
import 'package:libroam/ui/chapters_page.dart';
import 'package:libroam/ui/cover.dart';
import 'package:libroam/ui/player_bar.dart';
import 'package:libroam/ui/position_builder.dart';
import 'package:libroam/ui/save_problem.dart';
import 'package:libroam/ui/speed_sheet.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:libroam/ui/theme.dart';
import 'package:libroam/ui/time.dart';
import 'package:libroam/ui/timer_sheet.dart';
import 'package:material_ui/material_ui.dart';

void openPlayer(BuildContext context, AppStore store) =>
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (context) => PlayerPage(store)));

/// Everything to control what is playing. Empty if that stops.
class PlayerPage extends StatelessWidget {
  const PlayerPage(this.store, {super.key});

  final AppStore store;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ValueListenableBuilder(
      valueListenable: store.playback.state,
      builder: (context, state, _) {
        if (state == null) return const SizedBox.shrink();
        final book = store.library.find(state.isbn);
        return ListenableBuilder(
          listenable: Listenable.merge([book]),
          builder: (context, _) => _content(context, state, book?.value),
        );
      },
    ),
  );

  Widget _content(BuildContext context, PlaybackState state, BookView? book) =>
      DecoratedBox(
        decoration: coverBackground(book?.color),
        child: CustomScrollView(
          slivers: [
            CoverAppBar(book?.color),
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
                                heroTag: PlayerBar.coverTag,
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
                          _Place(store),
                          const SizedBox(height: 16),
                          _buttons(state),
                          const SizedBox(height: 16),
                          PositionBuilder(
                            store.playback,
                            builder: (context, state, _) =>
                                _more(context, state),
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
        Semantics(
          liveRegion: true,
          child: Text(
            "This book can't be played. Remove its download, and download it "
            'again.',
            style: TextStyle(color: colors.error),
            textAlign: TextAlign.center,
          ),
        ),
    ];
  }

  Widget _buttons(PlaybackState state) => ValueListenableBuilder(
    valueListenable: store.settings,
    builder: (context, settings, _) => Row(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 16,
      children: [
        _SkipButton(
          settings.skipBack,
          isForward: false,
          onPressed: store.skipBack,
        ),
        PlayButton(store, state, size: ButtonSizeVariant.large),
        _SkipButton(
          settings.skipForward,
          isForward: true,
          onPressed: store.skipForward,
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

/// The chapter and the seek bar.
class _Place extends StatefulWidget {
  const _Place(this.store);

  final AppStore store;

  @override
  State<_Place> createState() => _PlaceState();
}

class _PlaceState extends State<_Place> {
  /// Where the listener drags to.
  Duration? _dragged;

  AppStore get _store => widget.store;

  @override
  Widget build(BuildContext context) => PositionBuilder(
    _store.playback,
    builder: (context, state, position) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_store.playback.chapters.length > 1)
          _chapter(context, state, _dragged ?? position),
        const SizedBox(height: 16),
        _seekBar(context, state, _dragged ?? position),
      ],
    ),
  );

  /// The chapter that plays, between buttons for the ones next to it.
  Widget _chapter(
    BuildContext context,
    PlaybackState state,
    Duration position,
  ) {
    final chapters = _store.playback.chapters;
    final index = chapterAt(chapters, position) ?? 0;
    return Padding(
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
                onPressed: () => openChapters(
                  context,
                  chapters,
                  current: index,
                  onChosen: (start) => _store.playFrom(state.isbn, start),
                ),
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
  }

  Widget _seekBar(
    BuildContext context,
    PlaybackState state,
    Duration position,
  ) {
    final duration = state.duration;
    final end = (duration ?? position).inMilliseconds.toDouble();
    return Column(
      children: [
        _SeekSteps(
          _store,
          position,
          duration,
          child: Slider(
            max: end,
            value: position.inMilliseconds.toDouble().clamp(0, end),
            onChanged: duration == null
                ? null
                : (value) => setState(
                    () => _dragged = Duration(milliseconds: value.round()),
                  ),
            onChangeEnd: (value) {
              _store.player.seekTo(Duration(milliseconds: value.round()));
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
                Text(formatTime(position)),
                if (duration != null)
                  Text(
                    '-${formatTime(atSpeed(duration - position, state.speed))}',
                  ),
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
      label: 'Position',
      value: describeTime(position),
      decreasedValue: describeTime(back.isNegative ? Duration.zero : back),
      increasedValue: describeTime(forward > end ? end : forward),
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

/// An arrow around how many seconds it skips.
class _SkipButton extends StatelessWidget {
  const _SkipButton(
    this.time, {
    required this.isForward,
    required this.onPressed,
  });

  final Duration time;
  final bool isForward;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton.filledTonal(
    style: const ButtonStyle(sizeVariant: ButtonSizeVariant.medium),
    icon: Stack(
      alignment: Alignment.center,
      children: [
        Transform.flip(
          flipX: isForward,
          child: const Icon(Icons.replay_rounded, size: 36),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          // Part of the icon, so it doesn't grow with the text.
          child: ExcludeSemantics(
            child: Text(
              '${time.inSeconds}',
              textScaler: TextScaler.noScaling,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    ),
    tooltip: '${isForward ? 'Forward' : 'Back'} ${time.inSeconds} seconds',
    onPressed: onPressed,
  );
}
