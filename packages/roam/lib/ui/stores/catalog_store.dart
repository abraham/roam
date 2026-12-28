import 'package:flutter/foundation.dart';
import 'package:roam/model/catalog_state.dart';
import 'package:roam/model/messages.dart';
import 'package:roam/model/remote_data.dart';

typedef ConnectState = RemoteData<void, ConnectProblem>;

/// Whether an account of Hardcover is connected, and connecting one.
final class CatalogStore {
  CatalogStore(this._send);

  final void Function(Command) _send;
  final _state = ValueNotifier(CatalogState.unavailable);
  final _connect = ValueNotifier<ConnectState>(const Initial());

  final _count = ValueNotifier<CatalogCounted?>(null);

  ValueListenable<CatalogState> get state => _state;

  /// Null until the engine says so.
  ValueListenable<CatalogCounted?> get count => _count;

  /// Not pending while the listener is in the browser, since they can stay there.
  ValueListenable<ConnectState> get connectState => _connect;

  void connect() {
    if (_connect.value is Pending) return;
    _connect.value = const Pending();
    _send(const ConnectCatalog());
  }

  /// The page of Hardcover was opened, or couldn't be.
  void leave({required bool isOpen}) => _connect.value = isOpen
      ? const Initial()
      : const Failure(ConnectProblem.noBrowser);

  /// The browser is back.
  void finish(String redirect) {
    _connect.value = const Pending();
    _send(FinishCatalogSignIn(redirect));
  }

  void disconnect() => _send(const DisconnectCatalog());

  void showCount(CatalogCounted event) => _count.value = event;

  void show(CatalogChanged event) {
    _state.value = event.state;
    if (event.state != CatalogState.connected) _count.value = null;
    if (event.state == CatalogState.connected && _connect.value is Pending) {
      _connect.value = const Success(null);
    }
  }

  void fail(ConnectProblem problem) {
    if (_connect.value is! Pending) return;
    _connect.value = problem == ConnectProblem.cancelled
        ? const Initial()
        : Failure(problem);
  }
}
