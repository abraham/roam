import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:roam/model/length.dart';
import 'package:roam/model/playback.dart';
import 'package:roam/model/settings.dart';
import 'package:roam/ui/chapters_sheet.dart';
import 'package:roam/ui/cover.dart';
import 'package:roam/ui/player_route.dart';
import 'package:roam/ui/position_builder.dart';
import 'package:roam/ui/save_problem.dart';
import 'package:roam/ui/start_builder.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/theme.dart';

/// What is playing, floating over the bottom of a page. Takes no space until a book is
/// played.
///
/// The `Scaffold` needs `extendBody`, so that the page goes on behind it. What is in the
/// page then gets the height of this as the padding at the bottom.
class PlayerBar extends StatelessWidget {
  const PlayerBar(this.store, {super.key});

  static const coverTag = 'player';
  static const _barTag = 'player bar';

  /// Wider, the buttons would be far apart.
  static const _maxWidth = 480.0;
  static const corners = BorderRadius.all(Radius.circular(28));
  static const _coverSize = 76.0;
  static const _padding = 10.0;
  static const _below = 8.0;
  static const _height = _coverSize + 2 * _padding;

  final AppStore store;

  static Color color(ColorScheme colors) => colors.surfaceContainerHigh;

  /// Where it is on the screen, without any problem above it.
  static Rect placeOn(BuildContext context) {
    final area = MediaQuery.paddingOf(context)
        .deflateRect(Offset.zero & MediaQuery.sizeOf(context));
    return Rect.fromCenter(
      center: Offset(area.center.dx, area.bottom - _below - _height / 2),
      width: min(area.width, _maxWidth) - 2 * pageMargin,
      height: _height,
    );
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _maxWidth),
        child: HeroMode(
          // As for the cover. Only one of them would leave the page otherwise.
          enabled: !MediaQuery.disableAnimationsOf(context),
          child: Stack(
            children: [
              // Every page has a bar of its own. This shows only one of them while pages
              // change, above both, so it seems to stay where it is.
              Hero(
                tag: _barTag,
                transitionOnUserGestures: true,
                // The page below can still have it at the size from when it was covered,
                // such as empty if nothing was playing then.
                createRectTween: (shown, _) =>
                    RectTween(begin: shown, end: shown),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Large text leaves space for the controls.
                    Flexible(
                      child: SaveProblem(
                        store,
                        builder: (context, text) => _Problem(text),
                      ),
                    ),
                    _Shown(store, builder: _bar),
                  ],
                ),
              ),
              // On its own, since it moves to the player, and a hero can't be in another.
              PositionedDirectional(
                start: pageMargin + _padding,
                bottom: _below + _padding,
                child: _Shown(store, builder: _cover),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _bar(BuildContext context, PlaybackState state) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state.hasFailed) const _Problem(PlaybackFailed()),
        _floating(
          color: color(colors),
          edge: colors.outlineVariant,
          child: PlayerBarControls(store),
        ),
      ],
    );
  }

  static Widget _floating({
    required Color color,
    required Color edge,
    required Widget child,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, _below),
    child: Material(
      color: color,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        // The page behind is almost black.
        side: BorderSide(color: edge),
        borderRadius: corners,
      ),
      child: child,
    ),
  );

  /// Says what is playing, since there is no space for the title.
  Widget _cover(BuildContext context, PlaybackState state) {
    final book = store.library.find(state.isbn)?.value;
    void open() => openPlayer(context, store);
    final cover = ExcludeSemantics(
      child: Tooltip(
        message: state.title,
        child: Stack(
          children: [
            if (book == null)
              Cover.other(store.covers, null, size: _coverSize)
            else
              Cover(
                store.covers,
                book,
                size: _coverSize,
                heroTag: coverTag,
                movesWithPage: true,
              ),
            // On top, since the cover would hide it.
            Positioned.fill(
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: open,
                  borderRadius: BorderRadius.circular(coverRadius(_coverSize)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return PositionBuilder(
      store.playback,
      builder: (context, state, position) => Semantics(
        container: true,
        button: true,
        label: [state.title, ?_describeTime(state, position)].join(', '),
        hint: 'Opens the player',
        onTap: open,
        child: cover,
      ),
    );
  }

  static String? _describeTime(PlaybackState state, Duration position) =>
      switch (state.duration) {
        final duration? =>
          '${formatLength(atSpeed(duration - position, state.speed))} left',
        null => null,
      };
}

/// Only there while a book is in the player. When the card to continue with one turns into
/// the player, that is after the card has, or there would be two players for a moment.
class _Shown extends StatelessWidget {
  const _Shown(this.store, {required this.builder});

  final AppStore store;
  final Widget Function(BuildContext context, PlaybackState state) builder;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      store.playback.state,
      store.playback.continuing,
    ]),
    builder: (context, _) => switch (store.playback.state.value) {
      final state? when store.playback.continuing.value == null => builder(
        context,
        state,
      ),
      _ => const SizedBox.shrink(),
    },
  );
}

/// What is in the bar, without the cover.
class PlayerBarControls extends StatelessWidget {
  const PlayerBarControls(this.store, {super.key});

  static const lineKey = ValueKey('progress');
  static const _lineHeight = 4.0;

  /// How much of the line the round corners cut off at each end.
  static const _hidden = 14.0;

  final AppStore store;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: store.playback.state,
    builder: (context, state, _) =>
        state == null ? const SizedBox.shrink() : _controls(context, state),
  );

  Widget _controls(BuildContext context, PlaybackState state) => Stack(
    children: [
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        height: _lineHeight,
        // Only this and what is said about it change every second.
        child: PositionBuilder(
          store.playback,
          builder: (context, state, position) =>
              _line(context, _part(state, position)),
        ),
      ),
      Padding(
        padding: const EdgeInsets.all(PlayerBar._padding),
        child: Row(
          children: [
            // For the cover.
            const SizedBox.square(dimension: PlayerBar._coverSize),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) =>
                    _buttons(state, isWide: constraints.maxWidth >= 168),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.format_list_bulleted_rounded),
              tooltip: 'Chapters',
              // Not every book has them.
              onPressed: store.playback.chapters.length > 1
                  ? () => openPlayingChapters(context, store)
                  : null,
            ),
          ],
        ),
      ),
    ],
  );

  /// On the smallest screens, there is just enough space for three small buttons.
  Widget _buttons(PlaybackState state, {required bool isWide}) =>
      ValueListenableBuilder(
        valueListenable: store.settings,
        builder: (context, settings, _) => Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: isWide ? 8 : 0,
          children: [
            SkipButton(
              settings.skipBack,
              isForward: false,
              onPressed: store.skipBack,
            ),
            PlayButton(
              store,
              state,
              size: isWide ? ButtonSizeVariant.medium : ButtonSizeVariant.small,
            ),
            SkipButton(
              settings.skipForward,
              isForward: true,
              onPressed: store.skipForward,
            ),
          ],
        ),
      );

  /// How far the book is, along the bottom of the bar.
  static Widget _line(BuildContext context, double part) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surfaceContainerHighest,
      child: LayoutBuilder(
        builder: (context, constraints) => Align(
          alignment: AlignmentDirectional.centerStart,
          child: SizedBox(
            width: _hidden + part * (constraints.maxWidth - 2 * _hidden),
            height: _lineHeight,
            child: ColoredBox(key: lineKey, color: colors.primary),
          ),
        ),
      ),
    );
  }

  static double _part(PlaybackState state, Duration position) =>
      switch (state.duration) {
        final duration? when duration > Duration.zero =>
          (position.inMilliseconds / duration.inMilliseconds).clamp(0, 1),
        _ => 0,
      };
}

/// Something that the listener has to know, above the player.
class _Problem extends StatelessWidget {
  const _Problem(this.text);

  final Widget text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PlayerBar._floating(
      color: colors.errorContainer,
      edge: colors.errorContainer,
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: colors.onErrorContainer),
          child: text,
        ),
      ),
    );
  }
}

/// Says why nothing plays.
class PlaybackFailed extends StatelessWidget {
  const PlaybackFailed({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: const Text(
      "This book can't be played. Remove its download, and download it again.",
      textAlign: TextAlign.center,
    ),
  );
}

/// Pauses or resumes.
class PlayButton extends StatelessWidget {
  const PlayButton(
    this.store,
    this.state, {
    this.size = ButtonSizeVariant.small,
    super.key,
  });

  final AppStore store;
  final PlaybackState state;
  final ButtonSizeVariant size;

  @override
  Widget build(BuildContext context) => StartBuilder(
    store.playback,
    state.isbn,
    builder: (context, isStarting) => _button(isStarting: isStarting),
  );

  Widget _button({required bool isStarting}) => IconButton.filled(
    // Round while there is something to start, and square while it plays.
    style: ButtonStyle(
      sizeVariant: size,
      shapeVariant: state.isPlaying
          ? ButtonShapeVariant.square
          : ButtonShapeVariant.round,
    ),
    icon: Icon(
      state.isPlaying
          ? Icons.pause_rounded
          : isStarting
          ? startingIcon
          : Icons.play_arrow_rounded,
    ),
    tooltip: state.isPlaying
        ? 'Pause'
        : isStarting
        ? 'Starting'
        : 'Resume',
    onPressed: state.isPlaying
        ? store.player.pause
        : () => store.play(state.isbn),
  );
}

/// An arrow around how many seconds it skips.
class SkipButton extends StatelessWidget {
  const SkipButton(
    this.time, {
    required this.isForward,
    required this.onPressed,
    this.isLarge = false,
    super.key,
  });

  final Duration time;
  final bool isForward;
  final VoidCallback onPressed;
  final bool isLarge;

  @override
  Widget build(BuildContext context) {
    final icon = Stack(
      alignment: Alignment.center,
      children: [
        Transform.flip(
          flipX: isForward,
          child: Icon(Icons.replay_rounded, size: isLarge ? 36 : 32),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          // Part of the icon, so it doesn't grow with the text.
          child: ExcludeSemantics(
            child: Text(
              '${time.inSeconds}',
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: isLarge ? 11 : 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ],
    );
    final tooltip =
        '${isForward ? 'Forward' : 'Back'} ${time.inSeconds} seconds';
    return isLarge
        ? IconButton.filledTonal(
            style: const ButtonStyle(sizeVariant: ButtonSizeVariant.medium),
            icon: icon,
            tooltip: tooltip,
            onPressed: onPressed,
          )
        : IconButton(icon: icon, tooltip: tooltip, onPressed: onPressed);
  }
}
