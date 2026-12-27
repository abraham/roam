import 'package:flutter/foundation.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/model/remote_data.dart';

/// The file of a cover. Why there is none doesn't matter to anyone.
typedef CoverState = RemoteData<String, void>;

/// Where the engine has put each cover, by its address.
final class CoverStore {
  CoverStore(this._send);

  final void Function(Command) _send;
  final _covers = <String, ValueNotifier<CoverState>>{};

  /// What was asked for since the last frame, the latest last.
  final _wanted = <String>{};

  /// The covers that were shown again since the engine last heard about it.
  final _used = <String>{};

  /// What was asked for and didn't come, the latest last.
  final _missing = <String>{};
  var _willSend = false;

  /// The file of a cover. Asks for it too, along with all others of the same frame.
  ValueListenable<CoverState> want(String url) {
    final cover = _cover(url);
    if (cover.value is! Success) {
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
    return cover;
  }

  void _sendWanted() {
    _willSend = false;
    if (_wanted.isEmpty) return;
    _missing
      ..removeAll(_wanted)
      ..addAll(_wanted);
    _wanted.forEach(_wait);
    _send(WantCovers([..._wanted.toList().reversed], used: [..._used]));
    _wanted.clear();
    _used.clear();
  }

  void show(CoverReady event) {
    _missing.remove(event.url);
    _cover(event.url).value = Success(event.path);
  }

  void fail(CoverFailed event) => _cover(event.url).value = const Failure(null);

  void _wait(String url) => _cover(url).value = const Pending();

  /// Asks for a cover again whose file at [path] is gone.
  void lose(String url, String path) {
    // Another widget can have said so already.
    if (_cover(url).value.dataOrNull != path) return;
    _cover(url).value = const Initial();
    want(url);
  }

  /// Asks again for the last ones that didn't come.
  void retry() {
    if (_missing.isEmpty) return;
    final urls = [..._missing.toList().reversed.take(20)];
    urls.forEach(_wait);
    _send(WantCovers(urls));
  }

  void clear() {
    for (final cover in _covers.values) {
      cover.value = const Initial();
    }
    _missing.clear();
    _used.clear();
  }

  ValueNotifier<CoverState> _cover(String url) =>
      _covers.putIfAbsent(url, () => ValueNotifier(const Initial()));
}
