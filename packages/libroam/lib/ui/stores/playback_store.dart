import 'package:flutter/foundation.dart';
import 'package:libroam/model/chapter_view.dart';
import 'package:libroam/model/playback.dart';

/// What is playing. Only the player listens to it, so a moving position never
/// rebuilds the library.
final class PlaybackStore {
  final _state = ValueNotifier<PlaybackState?>(null);
  String? _prepared;
  List<ChapterView> _chapters = const [];
  var _hasOwnSpeed = false;

  /// Null until a book is played.
  ValueListenable<PlaybackState?> get state => _state;

  /// The chapters of the book in [state].
  List<ChapterView> get chapters =>
      _state.value?.isbn == _prepared ? _chapters : const [];

  /// Whether the book in [state] has the speed that is for all books.
  bool get hasDefaultSpeed {
    final isbn = _state.value?.isbn;
    return isbn != null && isbn == _prepared && !_hasOwnSpeed;
  }

  void show(PlaybackState? state) => _state.value = state;

  /// Has to be called before the book is in [state].
  void prepare(PlaybackItem item) {
    _prepared = item.isbn;
    _chapters = item.chapters;
    _hasOwnSpeed = item.hasOwnSpeed;
  }

  /// The listener chose a speed for the book in [state].
  void keepSpeed() => _hasOwnSpeed = true;
}
