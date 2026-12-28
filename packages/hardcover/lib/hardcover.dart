/// An unofficial, read-only Dart client for the book catalog of Hardcover.
///
/// Connect an account with [HardcoverAuth], then use [HardcoverClient] with the access
/// token. Everything that fails throws a [HardcoverException].
library;

export 'src/auth.dart' hide codeChallenge;
export 'src/book.dart';
export 'src/client.dart';
export 'src/config.dart';
export 'src/exceptions.dart';
export 'src/series.dart';
