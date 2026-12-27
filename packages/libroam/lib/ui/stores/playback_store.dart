import 'package:flutter/foundation.dart';
import 'package:libroam/model/playback.dart';

/// What is playing. Only the player listens to it, so a moving position never
/// rebuilds the library.
final class PlaybackStore {
  final _state = ValueNotifier<PlaybackState?>(null);

  /// Null until a book is played.
  ValueListenable<PlaybackState?> get state => _state;

  void show(PlaybackState? state) => _state.value = state;
}
