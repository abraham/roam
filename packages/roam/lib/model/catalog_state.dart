/// Whether an account of Hardcover is connected, which knows more about series and
/// authors than Libro.fm.
enum CatalogState {
  /// This build can't connect one, or the engine hasn't said yet.
  unavailable,
  disconnected,
  connected,
}

enum ConnectProblem {
  /// The listener said no, or something else came back than what was waited for.
  cancelled,
  unreachable,

  /// Nothing on this device can open the page of Hardcover.
  noBrowser,
  failed,
}
