/// Logs an error that nothing expected, for `adb logcat -s flutter`.
///
/// Leaves out its message, which can quote what was being read, such as a token
/// or an email address.
void report(Object error, StackTrace stack) =>
    // ignore: avoid_print
    print('ENGINE_ERROR ${describe(error)}\n$stack');

/// The kind of error, without anything private.
String describe(Object error) => '${error.runtimeType}';
