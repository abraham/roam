/// Something that is loaded asynchronously, in one of four states.
sealed class RemoteData<T, E> {
  const RemoteData();

  /// Null in every state but [Success], for where the others look the same.
  T? get dataOrNull => null;

  @override
  bool operator ==(Object other) => other.runtimeType == runtimeType;

  @override
  int get hashCode => runtimeType.hashCode;
}

/// Nothing was asked for yet.
final class Initial<T, E> extends RemoteData<T, E> {
  const Initial();
}

final class Pending<T, E> extends RemoteData<T, E> {
  const Pending();
}

final class Success<T, E> extends RemoteData<T, E> {
  const Success(this.data);

  final T data;

  @override
  T get dataOrNull => data;

  @override
  bool operator ==(Object other) =>
      other is Success<T, E> && other.data == data;

  @override
  int get hashCode => data.hashCode;
}

final class Failure<T, E> extends RemoteData<T, E> {
  const Failure(this.error);

  final E error;

  @override
  bool operator ==(Object other) =>
      other is Failure<T, E> && other.error == error;

  @override
  int get hashCode => error.hashCode;
}

/// Why the engine didn't answer.
final class EngineProblem {
  const EngineProblem(this.reason);

  /// The kind of error, without anything private.
  final String reason;
}

/// What a page asked the engine for.
typedef Loaded<T> = RemoteData<T, EngineProblem>;
