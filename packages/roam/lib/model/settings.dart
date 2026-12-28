/// The order of the books in the library.
enum LibrarySort { newest, title, author, recentlyPlayed }

/// What the listener chose for all books.
final class Settings {
  const Settings({
    this.skipBack = const Duration(seconds: 15),
    this.skipForward = const Duration(seconds: 30),
    this.speed = 100,
    this.sort = LibrarySort.newest,
  });

  /// The choices for [skipBack] and [skipForward].
  static const skips = [
    Duration(seconds: 5),
    Duration(seconds: 10),
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(seconds: 45),
    Duration(seconds: 60),
  ];

  static const minSpeed = 50;
  static const maxSpeed = 300;

  final Duration skipBack;
  final Duration skipForward;

  /// Of books without one of their own, in percent.
  final int speed;
  final LibrarySort sort;

  Settings copyWith({
    Duration? skipBack,
    Duration? skipForward,
    int? speed,
    LibrarySort? sort,
  }) => Settings(
    skipBack: skipBack ?? this.skipBack,
    skipForward: skipForward ?? this.skipForward,
    speed: speed ?? this.speed,
    sort: sort ?? this.sort,
  );

  Object get _values => (skipBack, skipForward, speed, sort);

  @override
  bool operator ==(Object other) =>
      other is Settings && _values == other._values;

  @override
  int get hashCode => _values.hashCode;
}

/// How long [length] of audio takes at [speed] in percent.
Duration atSpeed(Duration length, int speed) => length * (100 / speed);
