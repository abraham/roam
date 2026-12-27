import 'dart:async';
import 'dart:developer';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/ui/stores/app_store.dart';

/// Logs how fast the app is, for the scripts in `tool/`. Only does something in
/// builds with `--dart-define=RECORD_FRAMES=true`.
///
/// - `FIRST_BOOKS`: when the first books were drawn, for `cold_start.sh`.
/// - `FRAMES`: frame times after each burst of scrolling, from the first touch on,
///   for `fling.sh`.
/// - `EVENT`: each event that took more than a millisecond to apply.
/// - `PAGE`: how long a page took to appear or go away, and the slowest frame while
///   it moved.
/// - `FILTER`: how long it took from choosing a filter until its books were drawn.
/// - `PLAY`: how long it took from tapping play until the player said it plays.
final class FrameRecorder extends NavigatorObserver {
  FrameRecorder() {
    SchedulerBinding.instance.addTimingsCallback(_record);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_touch);
  }

  static const enabled = bool.fromEnvironment('RECORD_FRAMES');
  static const _idle = Duration(seconds: 3);

  /// How long pages take to come to rest, and until all of that is reported.
  static const _movement = Duration(milliseconds: 1600);

  final _frames = <FrameTiming>[];
  final _events = <int>[];

  /// When the first touch since the last report was.
  int? _touched;
  int? _firstBooks;
  var _hasShownBooks = false;
  int? _played;

  /// When a filter was chosen.
  int? _filtered;

  /// When a page started to change.
  int? _changed;

  /// How long the last page took, and the frames right after it.
  (int end, double millis, List<FrameTiming> after)? _page;
  Timer? _timer;

  void watch(AppStore store) {
    store.library.filter.addListener(() => _filtered = Timeline.now);
    store.playback.state.addListener(() {
      final played = _played;
      if (played == null) return;
      if (store.playback.state.value?.isPlaying != true) return;
      _played = null;
      _log('PLAY ${_millis(Timeline.now - played)} ms');
    });
  }

  void seeCommand(Command command) {
    if (command is PlayBook) _played = Timeline.now;
  }

  void timeEvent(EngineEvent event, void Function() apply) {
    final watch = Stopwatch()..start();
    apply();
    final time = watch.elapsedMicroseconds;
    _events.add(time);
    if (time > 1000) _log('EVENT ${event.runtimeType} ${_millis(time)} ms');
    if (event is LibraryLoaded && event.books.isNotEmpty) {
      _firstBooks ??= Timeline.now;
    }
  }

  @override
  void didPush(Route<void> route, Route<void>? previousRoute) {
    if (previousRoute != null) _changed = Timeline.now;
  }

  @override
  void didPop(Route<void> route, Route<void>? previousRoute) =>
      _changed = Timeline.now;

  void _touch(PointerEvent event) {
    if (event is! PointerDownEvent || _touched != null) return;
    _touched = Timeline.now;
    _events.clear();
  }

  void _record(List<FrameTiming> frames) {
    if (_firstBooks case final books? when !_hasShownBooks) {
      if (_firstAfter(books, frames) case final frame?) {
        _hasShownBooks = true;
        final time = frame.timestampInMicroseconds(
          FramePhase.rasterFinishWallTime,
        );
        _log('FIRST_BOOKS ${time / 1e6}');
      }
    }
    _recordPage(frames);
    if (_filtered case final filtered?) {
      if (_firstAfter(filtered, frames) case final frame?) {
        _filtered = null;
        final end = frame.timestampInMicroseconds(FramePhase.rasterFinish);
        _log('FILTER ${_millis(end - filtered)} ms');
      }
    }

    final touched = _touched;
    if (touched == null) return;
    // Frames are reported a while after they were drawn.
    _frames.addAll([
      for (final frame in frames)
        if (frame.timestampInMicroseconds(FramePhase.vsyncStart) >= touched)
          frame,
    ]);
    _timer?.cancel();
    _timer = Timer(_idle, _report);
  }

  void _recordPage(List<FrameTiming> frames) {
    if (_changed case final changed?) {
      if (_firstAfter(changed, frames) case final frame?) {
        final end = frame.timestampInMicroseconds(FramePhase.rasterFinish);
        _page = (end, (end - changed) / 1000, []);
        _changed = null;
        Timer(_movement, _reportPage);
      }
    }
    if (_page case (final end, _, final after)?) {
      after.addAll([
        for (final frame in frames)
          if (frame.timestampInMicroseconds(FramePhase.buildStart) > end) frame,
      ]);
    }
  }

  void _reportPage() {
    final page = _page;
    if (page == null) return;
    _page = null;
    final (_, millis, after) = page;
    final slowest = after.map(_slowerPart).fold(0, max);
    _log(
      'PAGE ${millis.toStringAsFixed(1)} ms, then up to '
      '${_millis(slowest)} ms per frame',
    );
  }

  void _report() {
    _touched = null;
    if (_frames.isEmpty) return;
    final display = PlatformDispatcher.instance.displays.first;
    final slow = [
      for (final frame in _frames)
        if (_slowerPart(frame) > 16667) frame,
    ];
    final ui = [for (final f in _frames) f.buildDuration.inMicroseconds];
    final raster = [for (final f in _frames) f.rasterDuration.inMicroseconds];
    _log(
      'FRAMES count=${_frames.length} display=${display.refreshRate.round()}Hz '
      'over16ms=${slow.length}\n'
      'FRAMES ui     ${_summary(ui)}\n'
      'FRAMES raster ${_summary(raster)}\n'
      'FRAMES event  ${_summary(_events)}',
    );
    final start = _frames.first.timestampInMicroseconds(FramePhase.vsyncStart);
    for (final frame in slow.take(10)) {
      final at = frame.timestampInMicroseconds(FramePhase.vsyncStart) - start;
      _log(
        'FRAMES slow   at=${(at / 1e6).toStringAsFixed(2)}s '
        'ui=${_millis(frame.buildDuration.inMicroseconds)} '
        'raster=${_millis(frame.rasterDuration.inMicroseconds)} ms',
      );
    }
    _frames.clear();
    _events.clear();
  }

  static FrameTiming? _firstAfter(int time, List<FrameTiming> frames) => frames
      .where((f) => f.timestampInMicroseconds(FramePhase.buildStart) >= time)
      .firstOrNull;

  static int _slowerPart(FrameTiming frame) => max(
    frame.buildDuration.inMicroseconds,
    frame.rasterDuration.inMicroseconds,
  );

  static String _summary(List<int> micros) {
    if (micros.isEmpty) return 'none';
    micros.sort();
    String at(double part) =>
        _millis(micros[((micros.length - 1) * part).round()]);
    return 'p50=${at(0.5)} p90=${at(0.9)} p99=${at(0.99)} max=${at(1)} ms '
        '(${micros.length})';
  }

  static String _millis(int micros) => (micros / 1000).toStringAsFixed(2);

  static void _log(String message) =>
      // The scripts read this from the log.
      // ignore: avoid_print
      print(message);
}
