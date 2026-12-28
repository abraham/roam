import 'package:flutter/foundation.dart';
import 'package:roam/model/chapter_view.dart';
import 'package:roam/model/playback.dart';
import 'package:roam/model/remote_data.dart';

enum StartProblem {
  /// Its file is gone, so it has to be downloaded again.
  audioMissing,
  failed,
}

/// From asking for a book until the player gets it. Libro.fm is asked for the position in
/// between, which can take two seconds.
typedef StartState = RemoteData<void, StartProblem>;

/// What is playing. Only the player listens to it, so a moving position never
/// rebuilds the library.
final class PlaybackStore {
  final _state = ValueNotifier<PlaybackState?>(null);
  final _start = ValueNotifier<StartState>(const Initial());
  final _continuing = ValueNotifier<String?>(null);
  String? _starting;
  Duration? _startingFrom;
  String? _prepared;
  List<ChapterView> _chapters = const [];
  var _hasOwnSpeed = false;

  /// Null until a book is played.
  ValueListenable<PlaybackState?> get state => _state;

  /// How starting the book that was asked for last goes.
  ValueListenable<StartState> get startState => _start;

  /// The ISBN of the book that [startState] is about.
  String? get starting => _starting;

  /// The ISBN of the book whose card in the library is turning into the player. The card
  /// stays until it has, although the book can be in [state] sooner.
  ValueListenable<String?> get continuing => _continuing;

  /// The chapters of the book in [state].
  List<ChapterView> get chapters =>
      _state.value?.isbn == _prepared ? _chapters : const [];

  /// Whether the book in [state] has the speed that is for all books.
  bool get hasDefaultSpeed {
    final isbn = _state.value?.isbn;
    return isbn != null && isbn == _prepared && !_hasOwnSpeed;
  }

  void show(PlaybackState? state) => _state.value = state;

  void startContinuing(String isbn) => _continuing.value = isbn;
  void endContinuing() => _continuing.value = null;

  /// Where the listener chose to start [starting], or null for where they were.
  Duration? get startingFrom => _startingFrom;

  void start(String isbn, {Duration? from}) {
    _starting = isbn;
    _startingFrom = from;
    // Also tells others when it was another book.
    _start
      ..value = const Initial()
      ..value = const Pending();
  }

  /// Null if it worked. Only the last book that was asked for matters.
  void endStart(String isbn, StartProblem? problem) {
    if (_starting != isbn || _start.value is! Pending) return;
    _start.value = problem == null ? const Success(null) : Failure(problem);
  }

  /// Something else is played instead, or the listener has to choose a place first.
  void cancelStart() => _start.value = const Initial();

  /// Whether the book is still the one to start.
  bool isWanted(String isbn) =>
      _starting == null || _starting == isbn && _start.value is! Initial;

  /// Has to be called before the book is in [state].
  void prepare(PlaybackItem item) {
    _prepared = item.isbn;
    _chapters = item.chapters;
    _hasOwnSpeed = item.hasOwnSpeed;
  }

  /// The listener chose a speed for the book in [state].
  void keepSpeed() => _hasOwnSpeed = true;
}
