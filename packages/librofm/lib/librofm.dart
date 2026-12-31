/// An unofficial Dart client for Libro.fm.
///
/// Sign in with [LibroFmAuth], then use [LibroFmClient] with the access token.
/// [LibroFmStore] needs neither. All of them need a [LibroFmConfig], which says
/// which app is asking.
/// Everything that fails throws a [LibroFmException].
library;

/// What this package needs of dio. Import that for anything else, such as interceptors.
export 'package:dio/dio.dart' show CancelToken, Dio;

export 'src/auth.dart';
export 'src/book.dart';
export 'src/book_update.dart';
export 'src/client.dart';
export 'src/config.dart';
export 'src/download_manifest.dart' hide parseDownloadManifest;
export 'src/exceptions.dart';
export 'src/listening_position.dart';
export 'src/store.dart';
export 'src/update_result.dart';
