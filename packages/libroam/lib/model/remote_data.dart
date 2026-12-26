/// Something that is loaded asynchronously, in one of four states.
sealed class RemoteData<T, E> {
  const RemoteData();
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
}

final class Failure<T, E> extends RemoteData<T, E> {
  const Failure(this.error);

  final E error;
}
