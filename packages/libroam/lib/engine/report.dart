import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

/// Logs an error that nothing expected.
///
/// Leaves out its message, which can quote what was being read, such as a token
/// or an email address.
void report(Object error, StackTrace stack) =>
    log('ENGINE_ERROR ${describe(error)}\n$stack');

/// For `adb logcat -s flutter`. Never log anything private.
void log(String message) =>
    // ignore: avoid_print
    print(message);

/// The kind of error, without anything private.
String describe(Object error) => switch (error) {
  SqliteException(:final extendedResultCode) =>
    'SqliteException $extendedResultCode',
  FileSystemException(:final osError?) =>
    'FileSystemException ${osError.errorCode}',
  _ => '${error.runtimeType}',
};
