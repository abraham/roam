import 'package:flutter/foundation.dart';
import 'package:libroam/model/messages.dart';

/// Where the engine has put each cover, by its address.
final class CoverStore {
  CoverStore(this._send);

  final void Function(Command) _send;
  final _paths = <String, ValueNotifier<String?>>{};

  /// What was asked for since the last frame, the latest last.
  final _wanted = <String>{};

  /// The covers that were shown again since the engine last heard about it.
  final _used = <String>{};

  /// What was asked for and didn't come, the latest last.
  final _missing = <String>{};
  var _willSend = false;

  /// The file of a cover, or null until the engine has it. Asks for it too, along
  /// with all others of the same frame.
  ValueListenable<String?> want(String url) {
    final path = _path(url);
    if (path.value == null) {
      _wanted
        ..remove(url)
        ..add(url);
      if (!_willSend) {
        _willSend = true;
        Future.microtask(_sendWanted);
      }
    } else {
      _used.add(url);
    }
    return path;
  }

  void _sendWanted() {
    _willSend = false;
    if (_wanted.isEmpty) return;
    _missing
      ..removeAll(_wanted)
      ..addAll(_wanted);
    _send(WantCovers([..._wanted.toList().reversed], used: [..._used]));
    _wanted.clear();
    _used.clear();
  }

  void show(CoverReady event) {
    _missing.remove(event.url);
    _path(event.url).value = event.path;
  }

  /// Asks for a cover again whose file at [path] is gone.
  void lose(String url, String path) {
    // Another widget can have said so already.
    if (_path(url).value != path) return;
    _path(url).value = null;
    want(url);
  }

  /// Asks again for the last ones that didn't come.
  void retry() {
    if (_missing.isEmpty) return;
    _send(WantCovers([..._missing.toList().reversed.take(20)]));
  }

  void clear() {
    for (final path in _paths.values) {
      path.value = null;
    }
    _missing.clear();
    _used.clear();
  }

  ValueNotifier<String?> _path(String url) =>
      _paths.putIfAbsent(url, () => ValueNotifier(null));
}
