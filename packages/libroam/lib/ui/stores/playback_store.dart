import 'package:flutter/foundation.dart';
import 'package:libroam/model/chapter_view.dart';
import 'package:libroam/model/playback.dart';

/// What is playing. Only the player listens to it, so a moving position never
/// rebuilds the library.
final class PlaybackStore {
  final _state = ValueNotifier<PlaybackState?>(null);
  String? _chaptersOf;
  List<ChapterView> _chapters = const [];

  /// Null until a book is played.
  ValueListenable<PlaybackState?> get state => _state;

  /// The chapters of the book in [state].
  List<ChapterView> get chapters =>
      _state.value?.isbn == _chaptersOf ? _chapters : const [];

  void show(PlaybackState? state) => _state.value = state;

  /// Has to be called before the book is in [state].
  void prepare(PlaybackItem item) {
    _chaptersOf = item.isbn;
    _chapters = item.chapters;
  }
}
