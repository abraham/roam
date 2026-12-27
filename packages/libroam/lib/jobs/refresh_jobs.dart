import 'dart:async';

import 'package:flutter/services.dart';

/// Lets Android update the library while nobody looks at the app.
abstract interface class RefreshJobs {
  /// Has to be called first. [refresh] is called by Android, and returns whether
  /// to try again later.
  void attach(Future<bool> Function() refresh);

  /// Refreshes regularly from now on. Repeating this changes nothing.
  void schedule();

  /// Refreshes as soon as there is a network, and less and less often if that
  /// doesn't help.
  void retryLater();

  /// Undoes [schedule] and [retryLater].
  void cancel();
}

/// Controls `RefreshWorker`, through `RefreshChannel`.
final class AndroidRefreshJobs implements RefreshJobs {
  static const _channel = MethodChannel('dev.abraham.libroam/refreshes');

  @override
  void attach(Future<bool> Function() refresh) {
    _channel.setMethodCallHandler(
      (call) async => call.method == 'refresh' ? await refresh() : null,
    );
    unawaited(_channel.invokeMethod<void>('attach'));
  }

  @override
  void schedule() => unawaited(_channel.invokeMethod<void>('schedule'));

  @override
  void retryLater() => unawaited(_channel.invokeMethod<void>('retryLater'));

  @override
  void cancel() => unawaited(_channel.invokeMethod<void>('cancel'));
}
