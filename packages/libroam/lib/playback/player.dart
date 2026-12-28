import 'dart:async';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:libroam/model/playback.dart';

/// Plays one book at a time, also while the app isn't on the screen.
abstract interface class Player {
  /// Has to be called first. [onState] gets what is playing already, every
  /// change, and the position every few seconds. Null means that there is no book
  /// anymore. [findLastPlayed] is called when Android wants to continue the last
  /// book, such as for a headset while the app isn't running. [onSlept] is called
  /// after the sleep timer paused a book at a position.
  void attach(
    void Function(PlaybackState?) onState, {
    required void Function(String isbn, Duration position) onSlept,
    required Future<PlaybackItem?> Function() findLastPlayed,
  });

  void play(PlaybackItem item);
  void resume();
  void pause();
  void seekTo(Duration position);

  /// Of the book that is loaded, in percent. The pitch stays the same.
  void setSpeed(int speed);

  /// How far Android's own buttons go.
  void setSkips({required Duration back, required Duration forward});

  /// Pauses after playing for [duration], or where the chapter ends if it is null.
  /// Replaces the timer before.
  void startTimer(Duration? duration);
  void cancelTimer();

  /// Lets go of the book, such as before its file is deleted.
  void stop();
}

/// Controls `PlaybackService`, through `PlayerChannel`.
final class AndroidPlayer implements Player {
  static const _channel = MethodChannel('dev.abraham.libroam/player');

  @override
  void attach(
    void Function(PlaybackState?) onState, {
    required void Function(String isbn, Duration position) onSlept,
    required Future<PlaybackItem?> Function() findLastPlayed,
  }) {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'state':
          onState(_state(call.arguments));
        case 'slept':
          final arguments = call.arguments as Map<Object?, Object?>;
          onSlept(
            arguments['isbn']! as String,
            Duration(milliseconds: arguments['positionMs']! as int),
          );
        case 'lastPlayed':
          final item = await findLastPlayed();
          return item == null ? null : _arguments(item);
      }
    });
    unawaited(_channel.invokeMethod<void>('attach'));
  }

  @override
  void play(PlaybackItem item) =>
      unawaited(_channel.invokeMethod<void>('play', _arguments(item)));

  static Map<String, Object?> _arguments(PlaybackItem item) => {
    'isbn': item.isbn,
    'title': item.title,
    'authors': item.authors,
    'path': item.path,
    'coverPath': item.coverPath,
    'startMs': item.start.inMilliseconds,
    'speed': item.speed / 100,
    'chapterStartsMs': Int64List.fromList([
      for (final chapter in item.chapters) chapter.start.inMilliseconds,
    ]),
  };

  @override
  void resume() => unawaited(_channel.invokeMethod<void>('resume'));

  @override
  void pause() => unawaited(_channel.invokeMethod<void>('pause'));

  @override
  void seekTo(Duration position) =>
      unawaited(_channel.invokeMethod<void>('seekTo', position.inMilliseconds));

  @override
  void setSpeed(int speed) =>
      unawaited(_channel.invokeMethod<void>('setSpeed', speed / 100));

  @override
  void setSkips({required Duration back, required Duration forward}) =>
      unawaited(
        _channel.invokeMethod<void>('setSkips', [
          back.inMilliseconds,
          forward.inMilliseconds,
        ]),
      );

  @override
  void startTimer(Duration? duration) => unawaited(
    duration == null
        ? _channel.invokeMethod<void>('startChapterTimer')
        : _channel.invokeMethod<void>('startTimer', duration.inMilliseconds),
  );

  @override
  void cancelTimer() => unawaited(_channel.invokeMethod<void>('cancelTimer'));

  @override
  void stop() => unawaited(_channel.invokeMethod<void>('stop'));

  static PlaybackState? _state(Object? arguments) {
    final state = arguments as Map<Object?, Object?>?;
    if (state == null) return null;
    return PlaybackState(
      isbn: state['isbn']! as String,
      title: state['title']! as String,
      isPlaying: state['isPlaying']! as bool,
      position: Duration(milliseconds: state['positionMs']! as int),
      duration: switch (state['durationMs']) {
        final int duration => Duration(milliseconds: duration),
        _ => null,
      },
      time: clock.now(),
      speed: ((state['speed']! as double) * 100).round(),
      timer: state['hasTimer']! as bool
          ? SleepTimer(switch (state['timerLeftMs']) {
              final int left => Duration(milliseconds: left),
              _ => null,
            })
          : null,
      hasFailed: state['hasFailed']! as bool,
    );
  }
}
