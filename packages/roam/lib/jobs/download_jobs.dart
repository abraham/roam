import 'dart:async';

import 'package:flutter/services.dart';
import 'package:roam/model/messages.dart';

/// Asks Android for time to download, also while the app isn't on the screen.
abstract interface class DownloadJobs {
  /// Has to be called first. [send] gets a [DownloadJobStarted] and a
  /// [DownloadJobStopped] for each job, and for one that is running already.
  void attach(void Function(Command) send);

  /// Asks for a job. Does nothing if there is one.
  void schedule();

  /// Whether to say why notifications are useful, before [askForNotifications]. Only
  /// true once, so nobody is asked again and again.
  Future<bool> shouldExplainNotifications();

  /// Lets Android ask whether the progress of downloads can be a notification.
  void askForNotifications();
  void showProgress(DownloadJobProgress progress);
  void end(DownloadJobEnded event);

  /// Ends the running job, if any, because nothing works on it anymore.
  void abandon();
}

/// Controls `DownloadJob`, through `DownloadChannel`.
final class AndroidDownloadJobs implements DownloadJobs {
  static const _channel = MethodChannel('dev.abraham.roam/downloads');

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
  void schedule() => unawaited(_channel.invokeMethod<void>('schedule'));

  @override
  Future<bool> shouldExplainNotifications() async =>
      await _channel.invokeMethod<bool>('shouldExplainNotifications') ?? false;

  @override
  void askForNotifications() =>
      unawaited(_channel.invokeMethod<void>('askForNotifications'));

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
