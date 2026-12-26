/// Whether the audio of a book is on this device.
sealed class DownloadState {
  const DownloadState();
}

final class NotDownloaded extends DownloadState {
  const NotDownloaded();
}

/// Will start or continue when Android and the network allow it.
final class DownloadWaiting extends DownloadState {
  const DownloadWaiting();
}

final class Downloading extends DownloadState {
  const Downloading(this.percent);

  final int percent;

  @override
  bool operator ==(Object other) =>
      other is Downloading && percent == other.percent;

  @override
  int get hashCode => percent.hashCode;
}

final class Downloaded extends DownloadState {
  const Downloaded();
}

final class DownloadFailed extends DownloadState {
  const DownloadFailed(this.problem);

  final DownloadProblem problem;

  @override
  bool operator ==(Object other) =>
      other is DownloadFailed && problem == other.problem;

  @override
  int get hashCode => problem.hashCode;
}

/// These are saved by name, so renaming one needs a migration.
enum DownloadProblem {
  signedOut,

  /// Libro.fm has no M4B file of the book.
  noM4b,
  noSpace,
  failed,
}
