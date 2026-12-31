/// An unofficial Dart client for Libro.fm.
///
/// Sign in with [LibroFmAuth], then use [LibroFmClient] with the access token.
/// [LibroFmStore] needs neither. All of them need a [LibroFmConfig], which says
/// which app is asking.
/// Everything that fails throws a [LibroFmException].
library;

export 'src/auth.dart';
export 'src/book.dart';
export 'src/client.dart';
export 'src/config.dart';
export 'src/download_manifest.dart' hide parseDownloadManifest;
export 'src/exceptions.dart';
export 'src/listening_position.dart';
export 'src/store.dart';
