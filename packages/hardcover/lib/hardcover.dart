/// An unofficial, read-only Dart client for the book catalog of Hardcover.
///
/// Connect an account with [HardcoverAuth], then use [HardcoverClient.connected] with its
/// tokens. For a script of your own, [HardcoverClient] takes an API key. Everything that fails throws a [HardcoverException].
library;

/// What this package needs of dio. Import that for anything else, such as interceptors.
export 'package:dio/dio.dart' show CancelToken, Dio;

export 'src/auth.dart' hide codeChallenge;
export 'src/author_books.dart';
export 'src/book.dart' hide isMainPosition, parseAuthor, parseBook, readLabel;
export 'src/client.dart';
export 'src/config.dart';
export 'src/exceptions.dart';
export 'src/series.dart' hide parseSeriesEntry;
