import 'package:libroam/model/length.dart';
import 'package:libroam/model/playback.dart';
import 'package:libroam/model/settings.dart';
import 'package:libroam/ui/cover.dart';
import 'package:libroam/ui/player_page.dart';
import 'package:libroam/ui/position_builder.dart';
import 'package:libroam/ui/save_problem.dart';
import 'package:libroam/ui/start_builder.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:material_ui/material_ui.dart';

/// What is playing, at the bottom of every page. Opens the player. Takes no space
/// until a book is played.
class PlayerBar extends StatelessWidget {
  const PlayerBar(this.store, {super.key});

  static const coverTag = 'player';

  final AppStore store;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SaveProblem(
        store,
        builder: (context, text) {
          final colors = Theme.of(context).colorScheme;
          return ValueListenableBuilder(
            valueListenable: store.playback.state,
            builder: (context, state, text) => Material(
              color: colors.errorContainer,
              textStyle: TextStyle(color: colors.onErrorContainer),
              child: SafeArea(
                top: false,
                // The player is below it.
                bottom: state == null,
                child: Padding(padding: const EdgeInsets.all(12), child: text),
              ),
            ),
            child: text,
          );
        },
      ),
      _player(),
    ],
  );

  Widget _player() => PositionBuilder(
    store.playback,
    builder: (context, state, position) {
      final ThemeData(:textTheme, colorScheme: colors) = Theme.of(context);
      return Material(
        color: colors.surfaceContainerHigh,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: LinearProgressIndicator(value: _part(state, position)),
              ),
              Row(
                children: [
                  Expanded(
                    child: MergeSemantics(
                      child: Semantics(
                        hint: 'Opens the player',
                        child: InkWell(
                          onTap: () => openPlayer(context, store),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                            child: Row(
                              spacing: 12,
                              children: [
                                if (store.library.find(state.isbn)
                                    case final book?)
                                  Cover(
                                    store.covers,
                                    book.value,
                                    size: 48,
                                    heroTag: coverTag,
                                  ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        state.title,
                                        style: textTheme.titleMedium,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      if (_status(state, position)
                                          case final status?)
                                        Text(
                                          status,
                                          style: textTheme.bodySmall?.copyWith(
                                            color: colors.onSurfaceVariant,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: PlayButton(store, state),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );

  static double _part(PlaybackState state, Duration position) =>
      switch (state.duration) {
        final duration? when duration > Duration.zero =>
          (position.inMilliseconds / duration.inMilliseconds).clamp(0, 1),
        _ => 0,
      };

  static String? _status(PlaybackState state, Duration position) {
    if (state.hasFailed) return "This book can't be played";
    return switch (state.duration) {
      final duration? =>
        '${formatLength(atSpeed(duration - position, state.speed))} left',
      null => null,
    };
  }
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
