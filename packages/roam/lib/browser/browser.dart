import 'dart:async';

import 'package:flutter/services.dart';

/// Opens pages in the browser, and hears when one of them leads back to the app.
abstract interface class Browser {
  /// Has to be called first. [onRedirect] gets the whole URI.
  void attach(void Function(String redirect) onRedirect);

  /// Shows a page on top of the app. Returns false if nothing can.
  Future<bool> open(String url);
}

/// Controls `BrowserChannel`.
final class AndroidBrowser implements Browser {
  static const _channel = MethodChannel('dev.abraham.roam/browser');

  @override
  void attach(void Function(String redirect) onRedirect) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'redirect') onRedirect(call.arguments as String);
    });
    unawaited(_channel.invokeMethod<void>('attach'));
  }

  @override
  Future<bool> open(String url) async =>
      await _channel.invokeMethod<bool>('open', url) ?? false;
}
