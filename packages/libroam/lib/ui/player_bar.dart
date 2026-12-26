import 'dart:async';

import 'package:libroam/model/playback.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:libroam/ui/time.dart';
import 'package:material_ui/material_ui.dart';

/// Controls what is playing. Takes no space until a book is played.
class PlayerBar extends StatefulWidget {
  const PlayerBar(this.store, {super.key});

  final AppStore store;

  @override
  State<PlayerBar> createState() => _PlayerBarState();
}

class _PlayerBarState extends State<PlayerBar> with WidgetsBindingObserver {
  /// Moves the position while playing on the screen.
  Timer? _timer;

  /// Where the listener drags to.
  Duration? _dragged;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.store.playback.state.addListener(_update);
    _update();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.store.playback.state.removeListener(_update);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _update();

  void _update() {
    final isPlaying = widget.store.playback.state.value?.isPlaying ?? false;
    final isVisible = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.resumed || AppLifecycleState.inactive || null => true,
      _ => false,
    };
    if (isPlaying && isVisible) {
      _timer ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => setState(() {}),
      );
    } else {
      _timer?.cancel();
      _timer = null;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.store.playback.state.value;
    if (state == null) return const SizedBox.shrink();
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                state.hasFailed
                    ? "${state.title} can't be played"
                    : state.title,
                style: Theme.of(context).textTheme.titleMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              _seekBar(state),
              _buttons(state),
            ],
          ),
        ),
      ),
    );
  }

  Widget _seekBar(PlaybackState state) {
    final duration = state.duration;
    final position = _dragged ?? state.positionAt(DateTime.now());
    final end = (duration ?? position).inMilliseconds.toDouble();
    return Column(
      children: [
        Slider(
          max: end,
          value: position.inMilliseconds.toDouble().clamp(0, end),
          semanticFormatterCallback: (value) =>
              describeTime(Duration(milliseconds: value.round())),
          onChanged: duration == null
              ? null
              : (value) => setState(
                  () => _dragged = Duration(milliseconds: value.round()),
                ),
          onChangeEnd: (value) {
            widget.store.player.seekTo(Duration(milliseconds: value.round()));
            setState(() => _dragged = null);
          },
        ),
        Text(
          [
            formatTime(position),
            if (duration != null) formatTime(duration),
          ].join(' / '),
        ),
      ],
    );
  }

  Widget _buttons(PlaybackState state) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    spacing: 16,
    children: [
      IconButton(
        icon: const Icon(Icons.fast_rewind),
        tooltip: 'Back ${AppStore.skipBack.inSeconds} seconds',
        onPressed: () => widget.store.skip(-AppStore.skipBack),
      ),
      IconButton.filled(
        icon: Icon(state.isPlaying ? Icons.pause : Icons.play_arrow),
        tooltip: state.isPlaying ? 'Pause' : 'Resume',
        onPressed: state.isPlaying
            ? widget.store.player.pause
            : () => widget.store.play(state.isbn),
      ),
      IconButton(
        icon: const Icon(Icons.fast_forward),
        tooltip: 'Forward ${AppStore.skipForward.inSeconds} seconds',
        onPressed: () => widget.store.skip(AppStore.skipForward),
      ),
    ],
  );
}
