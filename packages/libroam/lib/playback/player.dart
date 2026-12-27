import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:libroam/model/playback.dart';

/// Plays one book at a time, also while the app isn't on the screen.
abstract interface class Player {
  /// Has to be called first. [onState] gets what is playing already, every
  /// change, and the position every few seconds. Null means that there is no book
  /// anymore. [findLastPlayed] is called when Android wants to continue the last
  /// book, such as for a headset while the app isn't running.
  void attach(
    void Function(PlaybackState?) onState, {
    required Future<PlaybackItem?> Function() findLastPlayed,
  });

  void play(PlaybackItem item);
  void resume();
  void pause();
  void seekTo(Duration position);

  /// Lets go of the book, such as before its file is deleted.
  void stop();
}

/// Controls `PlaybackService`, through `PlayerChannel`.
final class AndroidPlayer implements Player {
  static const _channel = MethodChannel('dev.abraham.libroam/player');

  @override
  void attach(
    void Function(PlaybackState?) onState, {
    required Future<PlaybackItem?> Function() findLastPlayed,
  }) {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'state':
          onState(_state(call.arguments));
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
      time: DateTime.now(),
      hasFailed: state['hasFailed']! as bool,
    );
  }
}
