import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/model/playback.dart';
import 'package:roam/ui/stores/playback_store.dart';

/// Builds again every second while a book plays on the screen, and whenever the
/// player does something. Rests while another page covers it.
class PositionBuilder extends StatefulWidget {
  const PositionBuilder(
    this.store, {
    required this.builder,
    this.instead,
    super.key,
  });

  final PlaybackStore store;

  /// While there is no book.
  final PlaybackState? instead;

  /// Not called while there is no book, and nothing [instead].
  final Widget Function(BuildContext, PlaybackState, Duration position) builder;

  @override
  State<PositionBuilder> createState() => _PositionBuilderState();
}

class _PositionBuilderState extends State<PositionBuilder>
    with WidgetsBindingObserver {
  Timer? _timer;
  var _isCovered = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.store.state.addListener(_update);
  }

  /// Also called when a page covers this one, or goes away. It is built again then.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isCovered = !TickerMode.valuesOf(context).enabled;
    _setTimer();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.store.state.removeListener(_update);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _update();

  void _update() => _isCovered ? _setTimer() : setState(_setTimer);

  void _setTimer() {
    final isPlaying = widget.store.state.value?.isPlaying ?? false;
    final isVisible = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.resumed || AppLifecycleState.inactive || null => true,
      _ => false,
    };
    if (isPlaying && isVisible && !_isCovered) {
      _timer ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => setState(() {}),
      );
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  Widget build(BuildContext context) =>
      switch (widget.store.state.value ?? widget.instead) {
        null => const SizedBox.shrink(),
        final state => widget.builder(
          context,
          state,
          state.positionAt(clock.now()),
        ),
      };
}
