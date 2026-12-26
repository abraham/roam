/// Why the library couldn't be updated.
enum LoadProblem {
  unreachable,
  signedOut,

  /// Libro.fm doesn't accept this version of the app.
  refused,
  failed,
}
