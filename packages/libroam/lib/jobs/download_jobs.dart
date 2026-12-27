import 'dart:async';

import 'package:flutter/services.dart';
import 'package:libroam/model/messages.dart';

/// Asks Android for time to download, also while the app isn't on the screen.
abstract interface class DownloadJobs {
  /// Has to be called first. [send] gets a [DownloadJobStarted] and a
  /// [DownloadJobStopped] for each job, and for one that is running already.
  void attach(void Function(Command) send);

  /// Asks for a job. Does nothing if there is one.
  ///
  /// [askForNotifications] only when the listener did something. The question leaves
  /// the app for a moment, so asking whenever it is opened would never end.
  void schedule({required bool askForNotifications});
  void showProgress(DownloadJobProgress progress);
  void end(DownloadJobEnded event);

  /// Ends the running job, if any, because nothing works on it anymore.
  void abandon();
}

/// Controls `DownloadJob`, through `DownloadChannel`.
final class AndroidDownloadJobs implements DownloadJobs {
  static const _channel = MethodChannel('dev.abraham.libroam/downloads');

  @override
  void attach(void Function(Command) send) {
    _channel.setMethodCallHandler((call) async {
      final jobId = call.arguments as int;
      switch (call.method) {
        case 'started':
          send(DownloadJobStarted(jobId));
        case 'stopped':
          send(DownloadJobStopped(jobId));
      }
    });
    unawaited(_channel.invokeMethod<void>('attach'));
  }

  @override
  void schedule({required bool askForNotifications}) =>
      unawaited(_channel.invokeMethod<void>('schedule', askForNotifications));

  @override
  void showProgress(DownloadJobProgress progress) => unawaited(
    _channel.invokeMethod<void>('progress', {
      'title': progress.title,
      'percent': progress.percent,
    }),
  );

  @override
  void end(DownloadJobEnded event) => unawaited(
    _channel.invokeMethod<void>('end', {
      'jobId': event.jobId,
      'retry': event.retry,
    }),
  );

  @override
  void abandon() => unawaited(_channel.invokeMethod<void>('abandon'));
}
