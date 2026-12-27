/// Why the library couldn't be updated.
///
/// These are saved by name, so renaming one needs a migration.
enum LoadProblem {
  unreachable,
  signedOut,

  /// Libro.fm doesn't accept this version of the app.
  refused,
  failed,
}
